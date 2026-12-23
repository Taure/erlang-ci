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
OTP_HELP = NEW_HELP + "\n  --otp         Also audit the OTP applications"
VERSION_HELP = OTP_HELP + "\n  --otp-version Audit this OTP release (e.g. 29.1.3)"


def run(help_text, otp="false", reach="false", provenance="false", otp_version=""):
    with tempfile.TemporaryDirectory() as temp:
        env = dict(
            os.environ,
            HELP=help_text,
            AUDIT_LEVEL="low",
            AUDIT_IGNORES="",
            AUDIT_OTP=otp,
            AUDIT_OTP_VERSION=otp_version,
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
code, args, _ = run(VERSION_HELP, otp_version="29.1.3")
check("otp-version passes --otp-version", code == 0 and args[0] == "ARGS: audit --level low --otp-version 29.1.3")
check("the JSON run keeps --otp-version", "--otp-version 29.1.3 --format json" in args[1])
code, args, out = run(OTP_HELP, otp_version="29.1.3")
check("a plugin with --otp but no --otp-version fails before auditing", code == 1 and args == [])
check("an old plugin names the otp-version pin", "::error::otp-version needs rebar3_audit 0.8" in out and '~> 0.8' in out)
code, args, _ = run(OTP_HELP)
check("otp-version is off by default", code == 0 and "--otp-version" not in args[0])
code, args, _ = run(VERSION_HELP, otp="true", otp_version="OTP-29.1.3", provenance="true")
check(
    "otp-version with the other flags",
    args[0] == "ARGS: audit --level low --otp --otp-version OTP-29.1.3 --provenance",
)
code, args, _ = run("no output option here")
check("no JSON run without --output", len(args) == 1)

print()
print("%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
