#!/usr/bin/env bash
# Static checks on ci.yml. Every checkout drops its credentials, so a later
# `git fetch` works on a public repository and fails on a private one. A job
# that reads origin/<base> has to get it from a full-history checkout.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/.github/workflows/ci.yml" <<'PY'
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

script = jobs["prepare-checks"]["steps"][0]["with"]["script"]
check("prepare-checks turns both shard inputs into lists", "'eunit-shards', 'ct-shards'" in script)

own = [str(s["uses"]) for job in jobs.values() for s in job.get("steps", []) if str(s.get("uses", "")).startswith("Taure/erlang-ci")]
versions = {use.split("@", 1)[1] for use in own}
check("every erlang-ci action is pinned to a release tag", bool(own) and all(re.fullmatch(r"v\d+\.\d+\.\d+", v) for v in versions))
check("every erlang-ci action is pinned to the same release", len(versions) == 1)
print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
