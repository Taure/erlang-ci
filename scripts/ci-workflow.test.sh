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
import subprocess
import sys
import tempfile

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
        "%s runs every job on inputs.runner or light-runner" % label,
        all(
            job.get("runs-on") in ("${{ inputs.runner }}", "${{ inputs.light-runner || inputs.runner }}")
            for job in workflow["jobs"].values()
        ),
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
check("ex_doc runs in the docs job, not the checks matrix", "ex_doc" not in script)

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
    if name == "docs":
        check("docs runs on a docs-only pull request", "needs.changes.outputs.code" not in str(job.get("if", "")))
    elif "changes" in needs(job) or "always()" in str(job.get("if", "")):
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
check(
    "semver may read pull requests and nothing more",
    semver.get("permissions") == {"contents": "read", "pull-requests": "read"},
)
check_step = step(semver, "Check the PR title against the API change")
check(
    "semver passes the token, repository, number and event title through the environment",
    check_step["env"]
    == {
        "GH_TOKEN": "${{ github.token }}",
        "REPO": "${{ github.repository }}",
        "NUMBER": "${{ github.event.pull_request.number }}",
        "EVENT_TITLE": "${{ github.event.pull_request.title }}",
    },
)


def title_check(gh=None, rebar3_code=0):
    with tempfile.TemporaryDirectory() as temp:
        bin_dir = os.path.join(temp, "bin")
        os.makedirs(bin_dir)
        gh_args = os.path.join(temp, "gh_args")
        rebar3_args = os.path.join(temp, "rebar3_args")
        fakes = {"rebar3": 'printf "%%s\\n" "$@" > "%s"\nexit %d\n' % (rebar3_args, rebar3_code)}
        if gh is not None:
            out, code = gh
            fakes["gh"] = 'printf "%%s\\n" "$@" > "%s"\nprintf "%%s" "$FAKE_GH_OUT"\nexit %d\n' % (gh_args, code)
        for name, body in fakes.items():
            path = os.path.join(bin_dir, name)
            with open(path, "w") as handle:
                handle.write("#!/bin/sh\n" + body)
            os.chmod(path, 0o755)
        env = {
            "PATH": bin_dir,
            "GH_TOKEN": "token",
            "REPO": "Taure/example",
            "NUMBER": "7",
            "EVENT_TITLE": 'fix: old "title" $(touch pwned)',
            "FAKE_GH_OUT": gh[0] if gh else "",
        }
        result = subprocess.run(
            ["/bin/bash", "-eo", "pipefail", "-c", check_step["run"]], cwd=temp, env=env, capture_output=True, text=True
        )

        def read(path):
            return open(path).read().splitlines() if os.path.exists(path) else None

        return {
            "code": result.returncode,
            "out": result.stdout,
            "gh": read(gh_args),
            "rebar3": read(rebar3_args),
            "pwned": os.path.exists(os.path.join(temp, "pwned")),
        }


r = title_check(gh=('feat!: new "title" $(touch pwned)', 0))
check("the title check asks the API for this pull request", r["gh"] == ["api", "repos/Taure/example/pulls/7", "--jq", ".title"])
check(
    "the title check uses the current title, verbatim",
    r["code"] == 0 and r["rebar3"] == ["semver", "--title", 'feat!: new "title" $(touch pwned)'] and not r["pwned"],
)
check("the title check warns of nothing when the API answers", "::warning::" not in r["out"])

for label, gh in [("the API call fails", ("", 1)), ("the API returns no title", ("", 0)), ("gh is missing", None)]:
    r = title_check(gh=gh)
    check(
        "the title check falls back to the event title when %s" % label,
        r["code"] == 0 and r["rebar3"] == ["semver", "--title", 'fix: old "title" $(touch pwned)'] and not r["pwned"],
    )
    check(
        "the title check warns how to grant the permission when %s" % label,
        "::warning::" in r["out"] and "pull-requests: read" in r["out"],
    )

r = title_check(gh=("feat: x", 0), rebar3_code=1)
check("the title check fails when rebar3 semver fails", r["code"] == 1)
check(
    "no run step interpolates an expression",
    not any("${{" in str(s.get("run", "")) for s in semver["steps"]),
)
check("semver-plugin-ref defaults to an exact Hex version", re.fullmatch(r"\d+\.\d+\.\d+", inputs["semver-plugin-ref"]["default"]) is not None)

names = [s.get("name") for s in semver["steps"]]
load_step = step(semver, "Load rebar3_semver")
check(
    "semver loads the plugin after installing it and before the title check",
    names.index("Install rebar3_semver") < names.index("Load rebar3_semver") < names.index("Check the PR title against the API change"),
)


def load_check(rebar3_code):
    with tempfile.TemporaryDirectory() as temp:
        bin_dir = os.path.join(temp, "bin")
        os.makedirs(bin_dir)
        rebar3_args = os.path.join(temp, "rebar3_args")
        path = os.path.join(bin_dir, "rebar3")
        with open(path, "w") as handle:
            handle.write('#!/bin/sh\nprintf "%%s\\n" "$@" > "%s"\nexit %d\n' % (rebar3_args, rebar3_code))
        os.chmod(path, 0o755)
        env = {"PATH": bin_dir, "PLUGIN_REF": "9.9.9"}
        result = subprocess.run(
            ["/bin/bash", "-eo", "pipefail", "-c", load_step["run"]], cwd=temp, env=env, capture_output=True, text=True
        )
        args = open(rebar3_args).read().splitlines() if os.path.exists(rebar3_args) else None
        return {"code": result.returncode, "out": result.stdout, "rebar3": args}


r = load_check(0)
check("the load step asks rebar3 for the semver task", r["code"] == 0 and r["rebar3"] == ["help", "semver"])
check("the load step is silent when the plugin loads", "::error::" not in r["out"])
r = load_check(1)
check("the load step fails when rebar3 cannot load the plugin", r["code"] == 1)
check("the load step names the ref it could not load", "::error::" in r["out"] and "9.9.9" in r["out"])
check("the load step reads the ref from the environment", load_step["env"] == {"PLUGIN_REF": "${{ inputs.semver-plugin-ref }}"})

steps = [s for job in jobs.values() for s in job.get("steps", [])]
for path in glob.glob(os.path.join(os.path.dirname(sys.argv[1]), "..", "..", "**", "action.yml"), recursive=True):
    with open(path) as handle:
        steps += yaml.safe_load(handle).get("runs", {}).get("steps", [])
uses = [str(job["uses"]) for job in jobs.values() if "uses" in job] + [str(s.get("uses", "")) for s in steps]
own = [use for use in uses if use.lower().startswith("taure/erlang-ci")]
fetched = [s.get("with", {}) for s in steps if str(s.get("with", {}).get("repository", "")).lower() == "taure/erlang-ci"]
versions = {use.split("@", 1)[1] if "@" in use else "" for use in own} | {str(w.get("ref", "")) for w in fetched}
check("ci.yml uses erlang-ci actions and checks out erlang-ci", bool(own) and bool(fetched))
check("every erlang-ci reference is pinned to a full commit SHA", all(re.fullmatch(r"[0-9a-f]{40}", v) for v in versions))
check("every erlang-ci reference is pinned to the same commit", len(versions) == 1)
light = {"changes", "prepare-checks", "suppression-guard", "summary", "ci-ok"}
check("light-runner defaults to empty", inputs["light-runner"]["default"] == "")
for name, job in sorted(jobs.items()):
    if "runs-on" not in job:
        continue
    installs_otp = any(re.match(r"taure/erlang-ci@", str(s.get("uses", "")), re.I) for s in job.get("steps", []))
    if name in light:
        check("%s runs on light-runner, else runner" % name, job["runs-on"] == "${{ inputs.light-runner || inputs.runner }}")
        check("%s installs no OTP" % name, not installs_otp)
    else:
        check("%s runs on runner" % name, job["runs-on"] == "${{ inputs.runner }}")
workflow_permissions = yaml.safe_load(open(sys.argv[1])).get("permissions") or {}
check("ci.yml itself requests only contents: read", workflow_permissions == {"contents": "read"})
write_jobs = [
    name for name, job in sorted(jobs.items())
    if any(str(level) == "write" for level in (job.get("permissions") or {}).values())
]
check("no ci.yml job requests a write permission (write jobs live in dependency-submission.yml and summary.yml)", write_jobs == [])
check("dependency-submission.yml and summary.yml exist", all(os.path.exists(os.path.join(os.path.dirname(sys.argv[1]), f)) for f in ("dependency-submission.yml", "summary.yml")))
for wf, want in [
    ("dependency-submission.yml", {"contents": "write"}),
    ("summary.yml", {"contents": "read", "pull-requests": "write"}),
]:
    doc = yaml.safe_load(open(os.path.join(os.path.dirname(sys.argv[1]), wf)))
    jobs = doc["jobs"]
    check("%s sets no top-level permissions that downgrade a write caller" % wf, "permissions" not in doc)
    check("%s single job requests its write scope" % wf, len(jobs) == 1 and list(jobs.values())[0].get("permissions") == want)

ci_doc = yaml.safe_load(open(sys.argv[1]))
ci_jobs = ci_doc["jobs"]
ci_outputs = (ci_doc.get("on", ci_doc.get(True)) or {})["workflow_call"].get("outputs") or {}
summary_doc = yaml.safe_load(open(os.path.join(os.path.dirname(sys.argv[1]), "summary.yml")))
summary_inputs = (summary_doc.get("on", summary_doc.get(True)) or {})["workflow_call"]["inputs"]
for name in sorted(i for i in summary_inputs if i.endswith("-json")):
    out = ci_outputs.get(name) or {}
    m = re.fullmatch(r"\$\{\{ jobs\.([\w-]+)\.outputs\.([\w-]+) \}\}", str(out.get("value", "")))
    check("ci.yml exposes %s for summary.yml from a real job output" % name,
          bool(m) and m.group(2) in (ci_jobs.get(m.group(1), {}).get("outputs") or {}))

print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
