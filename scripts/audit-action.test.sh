#!/usr/bin/env bash
# Runs the audit action's script against a stubbed rebar3 and checks the
# arguments it passes.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/audit/action.yml" <<'PY'
import os
import subprocess
import sys
import tempfile

import yaml

action = yaml.safe_load(open(sys.argv[1]))
script = next(s for s in action["runs"]["steps"] if s.get("id") == "audit")["run"]
passed = failed = 0


def check(name, ok):
    global passed, failed
    if ok:
        passed += 1
        print("  PASS: %s" % name)
    else:
        failed += 1
        print("  FAIL: %s" % name)


STUB = """
timeout() { shift; "$@"; }
rebar3() {
  if [ "$1" = help ]; then printf '%s\\n' "$HELP" >&2; return 0; fi
  echo "ARGS: $*" >> "$RUNNER_TEMP/calls"
}
"""

OLD_HELP = "  -o, --output  Write json or openvex output"
NEW_HELP = OLD_HELP + "\n  --provenance  Verify the build provenance attestations"


def run(help_text, otp="false", reach="false", provenance="false"):
    with tempfile.TemporaryDirectory() as temp:
        env = dict(
            os.environ,
            HELP=help_text,
            AUDIT_LEVEL="low",
            AUDIT_IGNORES="",
            AUDIT_OTP=otp,
            AUDIT_REACHABILITY=reach,
            AUDIT_PROVENANCE=provenance,
            RUNNER_TEMP=temp,
            GITHUB_OUTPUT=os.path.join(temp, "out"),
        )
        result = subprocess.run(["bash", "-eo", "pipefail", "-c", STUB + script], env=env, capture_output=True, text=True)
        calls = os.path.join(temp, "calls")
        args = open(calls).read().splitlines() if os.path.exists(calls) else []
        return result.returncode, args, result.stdout


print("=== audit/action.yml ===")
code, args, _ = run(NEW_HELP, provenance="true")
check("provenance passes --provenance", code == 0 and args[0] == "ARGS: audit --level low --provenance")
check("the JSON run keeps --provenance", "--provenance --format json" in args[1])
code, args, out = run(OLD_HELP, provenance="true")
check("an old plugin fails before auditing", code == 1 and args == [])
check("an old plugin names the pin", "::error::provenance needs rebar3_audit 0.6" in out and '~> 0.7' in out)
code, args, _ = run(OLD_HELP)
check("an old plugin without provenance still audits", code == 0 and args[0] == "ARGS: audit --level low")
code, args, _ = run(NEW_HELP)
check("provenance is off by default", args[0] == "ARGS: audit --level low")
code, args, _ = run(NEW_HELP, otp="true", reach="true", provenance="true")
check("all flags together", args[0] == "ARGS: audit --level low --otp --reachability --provenance")
code, args, _ = run("no output option here")
check("no JSON run without --output", len(args) == 1)

print()
print("%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
