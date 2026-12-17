#!/usr/bin/env bash
# Static checks on ci.yml. Every checkout drops its credentials, so a later
# `git fetch` works on a public repository and fails on a private one. A job
# that reads origin/<base> has to get it from a full-history checkout.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/.github/workflows/ci.yml" <<'PY'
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
print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
