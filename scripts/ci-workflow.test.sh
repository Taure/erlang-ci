#!/usr/bin/env bash
# Static checks on ci.yml. Every checkout drops its credentials, so a later
# `git fetch` works on a public repository and fails on a private one. A job
# that reads origin/<base> has to get it from a full-history checkout.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/.github/workflows/ci.yml" <<'PY'
import glob
import os
import re
import sys

import yaml

passed = failed = 0


def check(name, ok):
    global passed, failed
    if ok:
        passed += 1
        print("  PASS: %s" % name)
    else:
        failed += 1
        print("  FAIL: %s" % name)


def checkout(job):
    found = [s for s in job["steps"] if str(s.get("uses", "")).startswith("actions/checkout@")]
    return found[0].get("with", {}) if found else {}


def reads_base(job):
    return any("origin/{0}" in str(s.get("with", {})) or "origin/${{ github.base_ref }}" in str(s.get("with", {})) for s in job["steps"])


with open(sys.argv[1]) as handle:
    jobs = yaml.safe_load(handle)["jobs"]

print("=== ci.yml ===")
for name, job in sorted(jobs.items()):
    with_ = checkout(job)
    if with_.get("persist-credentials") is False:
        check(
            "%s runs no git fetch after dropping credentials" % name,
            not any("git fetch" in str(s.get("run", "")) for s in job["steps"]),
        )
    if reads_base(job):
        depth = str(with_.get("fetch-depth", "1"))
        check("%s checks out full history for origin/<base>" % name, depth == "0" or "'0'" in depth)

check("some job reads origin/<base>", any(reads_base(job) for job in jobs.values()))


def step(job, name):
    return [s for s in job["steps"] if s.get("name") == name][0]


# A shard input has to reach three places in its job, or sharded legs run the
# whole suite each, or overwrite one another's coverdata.
for name, title, command in [("eunit", "EUnit", "eunit"), ("ct", "Common Test", "ct")]:
    job = jobs[name]
    key = "%s-shards" % name
    check(
        "%s reads its shard list from prepare-checks" % name,
        "needs.prepare-checks.outputs.%s" % key in job["strategy"]["matrix"]["shard"]
        and "prepare-checks" in job["needs"],
    )
    run = step(job, title)
    check(
        "%s runs proctor with the shard, and plain rebar3 without one" % name,
        'rebar3 proctor %s --shard "$SHARD"' % command in run["run"]
        and "rebar3 %s $" % command in run["run"]
        and "inputs.%s > 1" % key in run["env"]["SHARD"],
    )
    check(
        "%s names its coverdata after the shard" % name,
        "matrix.shard" in step(job, "Upload coverdata")["with"]["name"],
    )

for path in [sys.argv[1], os.path.join(os.path.dirname(sys.argv[1]), "release.yml")]:
    with open(path) as handle:
        workflow = yaml.safe_load(handle)
    runner = workflow[True]["workflow_call"]["inputs"]["runner"]
    label = os.path.basename(path)
    check("%s defaults runner to ubuntu-24.04" % label, runner["default"] == "ubuntu-24.04")
    check(
        "%s runs every job on inputs.runner" % label,
        all(job.get("runs-on") == "${{ inputs.runner }}" for job in workflow["jobs"].values()),
    )

with open(sys.argv[1]) as handle:
    inputs = yaml.safe_load(handle)[True]["workflow_call"]["inputs"]
audit = [s for s in jobs["audit"]["steps"] if str(s.get("uses", "")).lower().startswith("taure/erlang-ci/audit@")][0]
check(
    "audit-otp-version is a string input that defaults to empty",
    inputs["audit-otp-version"]["type"] == "string" and inputs["audit-otp-version"]["default"] == "",
)
check(
    "audit passes audit-otp-version to the action's otp-version",
    audit["with"].get("otp-version") == "${{ inputs.audit-otp-version }}",
)

script = jobs["prepare-checks"]["steps"][0]["with"]["script"]
check("prepare-checks turns both shard inputs into lists", "'eunit-shards', 'ct-shards'" in script)

def needs(job):
    n = job.get("needs", [])
    return [n] if isinstance(n, str) else n


# A docs-only pull request skips everything that the changes job gates, and
# CI OK reports for the run. A job that reaches neither would run anyway, and a
# job CI OK does not wait for could fail without failing the gate.
gate = jobs["ci-ok"]
check("CI OK is named CI OK and always runs", gate["name"] == "CI OK" and "always()" in gate["if"])
check(
    "CI OK waits for every job but the summary",
    set(needs(gate)) == set(jobs) - {"ci-ok", "summary"},
)
gate_env = gate["steps"][0]["env"]["FAILED"]
check(
    "CI OK fails on a failed or cancelled job",
    "contains(needs.*.result, 'failure')" in gate_env and "contains(needs.*.result, 'cancelled')" in gate_env,
)


def reaches_changes(name, seen=()):
    return any(n == "changes" or (n not in seen and reaches_changes(n, seen + (name,))) for n in needs(jobs[name]))


for name, job in sorted(jobs.items()):
    if name in ("changes", "ci-ok", "summary"):
        continue
    check("%s waits for the changes job" % name, reaches_changes(name))
    if "changes" in needs(job) or "always()" in str(job.get("if", "")):
        check(
            "%s skips a docs-only pull request" % name,
            "needs.changes.outputs.code == 'true'" in str(job.get("if", "")),
        )

check(
    "skip-paths defaults to the docs globs",
    inputs["skip-paths"]["default"].split() == ["docs/**", "**.md", "guides/**", "LICENSE", ".gitignore"],
)
classify = [s for s in jobs["changes"]["steps"] if s.get("id") == "classify"][0]
check(
    "changes classifies with the skip-paths input",
    classify["env"]["SKIP_PATHS"] == "${{ inputs.skip-paths }}" and "detect-changes.js" in classify["with"]["script"],
)

semver = jobs["semver"]
check(
    "semver is off by default and runs only on pull requests",
    inputs["enable-semver-check"]["default"] is False
    and "inputs.enable-semver-check" in semver["if"]
    and "github.event_name == 'pull_request'" in semver["if"],
)
check("semver checks out full history for the tags", str(checkout(semver).get("fetch-depth")) == "0")
check_step = step(semver, "Check the PR title against the API change")
check(
    "semver passes the PR title through the environment",
    check_step["env"]["TITLE"] == "${{ github.event.pull_request.title }}"
    and check_step["run"] == 'rebar3 semver --title "$TITLE"',
)
check(
    "no run step interpolates an expression",
    not any("${{" in str(s.get("run", "")) for s in semver["steps"]),
)
check("semver-plugin-ref defaults to an exact tag", re.fullmatch(r"v\d+\.\d+\.\d+", inputs["semver-plugin-ref"]["default"]) is not None)

steps = [s for job in jobs.values() for s in job.get("steps", [])]
for path in glob.glob(os.path.join(os.path.dirname(sys.argv[1]), "..", "..", "**", "action.yml"), recursive=True):
    with open(path) as handle:
        steps += yaml.safe_load(handle).get("runs", {}).get("steps", [])
uses = [str(job["uses"]) for job in jobs.values() if "uses" in job] + [str(s.get("uses", "")) for s in steps]
own = [use for use in uses if use.lower().startswith("taure/erlang-ci")]
fetched = [s.get("with", {}) for s in steps if str(s.get("with", {}).get("repository", "")).lower() == "taure/erlang-ci"]
versions = {use.split("@", 1)[1] if "@" in use else "" for use in own} | {str(w.get("ref", "")) for w in fetched}
check("ci.yml uses erlang-ci actions and checks out erlang-ci", bool(own) and bool(fetched))
check("every erlang-ci reference is pinned to a release tag", all(re.fullmatch(r"v\d+\.\d+\.\d+", v) for v in versions))
check("every erlang-ci reference is pinned to the same release", len(versions) == 1)
print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
