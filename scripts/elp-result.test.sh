#!/usr/bin/env bash
# Tests elp-result.sh directly, then runs the elp action's own lint and
# eqWAlize steps against a stubbed elp. The stub replays output shaped like
# elp 2026-08-10's, including the two ways it used to slip through: exit 101
# with nothing on stdout when rebar.config will not load, and exit 0 having
# eqWAlized only eqwalizer_support when the manifest names no project apps.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACTION="${1:-$ROOT/elp/action.yml}"
source "$ROOT/scripts/elp-result.sh"
set +e

PASS=0
FAIL=0

assert_eq() {
    local test_name="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        echo "  PASS: $test_name"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $test_name (expected '$expected', got '$actual')"
        FAIL=$((FAIL + 1))
    fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/proj/src" "$TMP/proj/test" "$TMP/proj/_build/test/lib/dep/src"
touch "$TMP/proj/src/proj_a.erl" "$TMP/proj/src/proj_b.erl" "$TMP/proj/test/proj_a_tests.erl"
touch "$TMP/proj/_build/test/lib/dep/src/dep_mod.erl"

ERROR='{"path":"src/proj_a.erl","line":4,"char":9,"endLine":4,"endChar":10,"code":"ELP","severity":"error","name":"eqWAlizer: incompatible_types","original":"X","replacement":null,"description":"x","docPath":null}'
WARNING='{"path":"src/proj_b.erl","line":1,"char":9,"endLine":1,"endChar":15,"code":"ELP","severity":"warning","name":"W0032 (maps_find_rather_than_syntax)","original":null,"replacement":null,"description":"x","docPath":null}'
SUPPORT_WARNING='{"path":"/home/runner/.cache/elp/eqwalizer_support/src/eqwalizer.erl","line":9,"char":10,"endLine":9,"endChar":39,"code":"ELP","severity":"warning","name":"W0054 (no_nowarn_suppressions)","original":null,"replacement":null,"description":"x","docPath":null}'

stats() {
    echo "--------------start of modules----------"
    printf '%s\n' "$@"
    echo "$# modules processed"
    echo "Memory usage:"
    echo "  allocated: 75mb"
    echo "  active: 82mb"
    echo "  resident: 136mb"
    echo
}

printf '%s\n' "$ERROR" > "$TMP/eqw-errors.out"
stats proj_a proj_b proj_a_tests >> "$TMP/eqw-errors.out"
stats proj_a proj_b proj_a_tests > "$TMP/eqw-clean.out"
printf '%s\n' "$ERROR" > "$TMP/eqw-errors-only.out"
stats eqwalizer eqwalizer_specs > "$TMP/eqw-support-only.out"
stats dep_mod > "$TMP/eqw-build-only.out"
stats > "$TMP/eqw-zero.out"
: > "$TMP/empty.out"
printf '%s\n' '{"path":"src/proj_a.erl","severity":"err' > "$TMP/eqw-truncated.out"
stats proj_a >> "$TMP/eqw-truncated.out"
printf '\033[0;32m%s\033[0m\n' "--------------start of modules----------" proj_a "1 modules processed" > "$TMP/eqw-ansi.out"
stats proj_a proj_b > "$TMP/eqw-stats-on-stderr.err"
stats eqwalizer eqwalizer_specs > "$TMP/eqw-support-on-stderr.err"
LOAD_ERR='Could not extract version information from rebar3. Error: "===> Error reading file rebar.config: 3: syntax error before: "'
printf '%s\n' "$LOAD_ERR" > "$TMP/load.err"
: > "$TMP/none.err"
echo "Errors found" > "$TMP/found.err"
printf '%s\n' "$WARNING" "$ERROR" > "$TMP/lint-diags.out"
printf '%s\n' "$SUPPORT_WARNING" > "$TMP/lint-support.out"
printf '%s\n' "$WARNING" "Loading rebar3 build_info" > "$TMP/lint-garbled.out"

rc_of() {
    (cd "$TMP/proj" && "$@" >/dev/null 2>&1)
    echo $?
}

echo "--- parsers ---"
assert_eq "reads the processed count" "3" "$(processed_count "$TMP/eqw-clean.out")"
assert_eq "no stats line, no count" "" "$(processed_count "$TMP/empty.out")"
assert_eq "reads the count through colour codes" "1" "$(processed_count "$TMP/eqw-ansi.out")"
assert_eq "lists the processed modules" "proj_a,proj_b,proj_a_tests," "$(listed_modules "$TMP/eqw-clean.out" | tr '\n' ',')"
assert_eq "project modules skip _build" "proj_a,proj_a_tests,proj_b," "$(project_modules "$TMP/proj" | tr '\n' ',')"
assert_eq "diagnostics keep only JSON lines" "1" "$(diagnostics "$TMP/eqw-errors.out" | wc -l | tr -d ' ')"

echo "--- check_eqwalize ---"
assert_eq "NO ERRORS with project modules passes" "0" "$(rc_of check_eqwalize "$TMP/eqw-clean.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "errors with project modules is still a result" "0" "$(rc_of check_eqwalize "$TMP/eqw-errors.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "empty output fails" "1" "$(rc_of check_eqwalize "$TMP/empty.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "load failure (exit 101, empty stdout) fails" "1" "$(rc_of check_eqwalize "$TMP/empty.out" "$TMP/load.err" 101 "$TMP/d")"
assert_eq "a missing exit code fails" "1" "$(rc_of check_eqwalize "$TMP/eqw-clean.out" "$TMP/none.err" missing "$TMP/d")"
assert_eq "only eqwalizer_support analysed fails" "1" "$(rc_of check_eqwalize "$TMP/eqw-support-only.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "only modules under _build fails" "1" "$(rc_of check_eqwalize "$TMP/eqw-build-only.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "zero modules processed fails" "1" "$(rc_of check_eqwalize "$TMP/eqw-zero.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "zero modules passes with allow-empty" "0" "$(ELP_ALLOW_EMPTY=true rc_of check_eqwalize "$TMP/eqw-zero.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "allow-empty still needs the stats line" "1" "$(ELP_ALLOW_EMPTY=true rc_of check_eqwalize "$TMP/empty.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "stats on stderr (elp 2026-10-14) pass" "0" "$(rc_of check_eqwalize "$TMP/empty.out" "$TMP/eqw-stats-on-stderr.err" 0 "$TMP/d")"
assert_eq "stats on stderr still need a project module" "1" "$(rc_of check_eqwalize "$TMP/empty.out" "$TMP/eqw-support-on-stderr.err" 0 "$TMP/d")"
assert_eq "truncated JSON fails" "1" "$(rc_of check_eqwalize "$TMP/eqw-truncated.out" "$TMP/none.err" 0 "$TMP/d")"
(cd "$TMP/proj" && check_eqwalize "$TMP/empty.out" "$TMP/load.err" 101 "$TMP/d" > "$TMP/msg" 2>&1)
assert_eq "a load failure shows elp's stderr" "1" "$(grep -c 'Could not extract version information' "$TMP/msg")"

echo "--- check_lint ---"
assert_eq "clean lint passes" "0" "$(rc_of check_lint "$TMP/empty.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "diagnostics with Errors found pass to the counter" "0" "$(rc_of check_lint "$TMP/lint-diags.out" "$TMP/found.err" 101 "$TMP/d")"
assert_eq "load failure (exit 101, empty stdout) fails" "1" "$(rc_of check_lint "$TMP/empty.out" "$TMP/load.err" 101 "$TMP/d")"
assert_eq "Errors found with no diagnostics fails" "1" "$(rc_of check_lint "$TMP/empty.out" "$TMP/found.err" 101 "$TMP/d")"
assert_eq "diagnostics with another stderr fails" "1" "$(rc_of check_lint "$TMP/lint-diags.out" "$TMP/load.err" 101 "$TMP/d")"
assert_eq "elp missing (exit 127) fails" "1" "$(rc_of check_lint "$TMP/empty.out" "$TMP/none.err" 127 "$TMP/d")"
assert_eq "non-JSON output fails" "1" "$(rc_of check_lint "$TMP/lint-garbled.out" "$TMP/none.err" 0 "$TMP/d")"
assert_eq "truncated JSON fails" "1" "$(rc_of check_lint "$TMP/eqw-truncated.out" "$TMP/found.err" 101 "$TMP/d")"

echo "--- elp action steps, stubbed elp ---"

# Runs one mode of the action (lint or eqwalize) in $TMP/proj with elp
# replaced by a function that prints $STUB_OUT, writes $STUB_ERR to stderr
# and exits $STUB_RC. Prints the extract step's exit code.
run_action() {
    local mode="$1" out="$2" err="$3" rc="$4" scope="${5:-all}" allow="${6:-false}"
    python3 - "$ACTION" "$mode" "$out" "$err" "$rc" "$scope" "$allow" "$TMP/proj" <<'PY'
import os
import subprocess
import sys
import tempfile

import yaml

action, mode, out, err, rc, scope, allow, proj = sys.argv[1:]
steps = {s.get("id"): s for s in yaml.safe_load(open(action))["runs"]["steps"]}
run_id, extract_id = ("lint", "lint-extract") if mode == "lint" else ("eqwalize", "eqwalize-extract")
stub = 'elp() { cat "%s"; cat "%s" >&2; return %s; }\n' % (out, err, rc)

with tempfile.TemporaryDirectory() as temp:
    env = dict(
        os.environ,
        GITHUB_ACTION_PATH=os.path.dirname(action),
        EQW_SCOPE=scope,
        EQW_BASE="",
        ELP_ALLOW_EMPTY=allow,
    )
    first = os.path.join(temp, "first")
    open(first, "w").close()
    env["GITHUB_OUTPUT"] = first
    subprocess.run(["bash", "-eo", "pipefail", "-c", stub + steps[run_id]["run"]],
                   cwd=proj, env=env, capture_output=True, text=True)
    recorded = dict(l.split("=", 1) for l in open(first).read().split() if "=" in l)
    env["ELP_RC"] = recorded.get("rc", "")
    env["GITHUB_OUTPUT"] = os.path.join(temp, "second")
    result = subprocess.run(["bash", "-eo", "pipefail", "-c", steps[extract_id]["run"]],
                            cwd=proj, env=env, capture_output=True, text=True)
    print(result.returncode)
PY
}

assert_eq "eqwalize: errors present fails" "1" "$(run_action eqwalize "$TMP/eqw-errors.out" "$TMP/none.err" 0)"
assert_eq "eqwalize: NO ERRORS with modules passes" "0" "$(run_action eqwalize "$TMP/eqw-clean.out" "$TMP/none.err" 0)"
assert_eq "eqwalize: empty output fails" "1" "$(run_action eqwalize "$TMP/empty.out" "$TMP/none.err" 0)"
assert_eq "eqwalize: load failure fails" "1" "$(run_action eqwalize "$TMP/empty.out" "$TMP/load.err" 101)"
assert_eq "eqwalize: errors with stats on stderr fails" "1" "$(run_action eqwalize "$TMP/eqw-errors-only.out" "$TMP/eqw-stats-on-stderr.err" 0)"
assert_eq "eqwalize: NO ERRORS with stats on stderr passes" "0" "$(run_action eqwalize "$TMP/empty.out" "$TMP/eqw-stats-on-stderr.err" 0)"
assert_eq "eqwalize: eqwalizer_support only fails" "1" "$(run_action eqwalize "$TMP/eqw-support-only.out" "$TMP/none.err" 0)"
assert_eq "eqwalize: zero modules passes with allow-empty" "0" "$(run_action eqwalize "$TMP/eqw-zero.out" "$TMP/none.err" 0 all true)"
assert_eq "eqwalize diff scope: load failure fails" "1" "$(run_action eqwalize "$TMP/empty.out" "$TMP/load.err" 101 diff)"
assert_eq "lint: errors present fails" "1" "$(run_action lint "$TMP/lint-diags.out" "$TMP/found.err" 101)"
assert_eq "lint: warnings only passes" "0" "$(run_action lint "$TMP/lint-support.out" "$TMP/found.err" 101)"
assert_eq "lint: clean passes" "0" "$(run_action lint "$TMP/empty.out" "$TMP/none.err" 0)"
assert_eq "lint: load failure fails" "1" "$(run_action lint "$TMP/empty.out" "$TMP/load.err" 101)"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
