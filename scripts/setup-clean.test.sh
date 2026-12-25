#!/usr/bin/env bash
# Runs the setup action's "Clean stale compile artifacts" step against a fake
# restored _build, with rebar3 stubbed out.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PASS=0
FAIL=0
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

assert() {
    local test_name="$1"
    shift
    if "$@"; then
        echo "  PASS: $test_name"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $test_name"
        FAIL=$((FAIL + 1))
    fi
}

python3 - "$ROOT/action.yml" "$TMPDIR/step.sh" <<'PY'
import sys
import yaml

steps = yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]
[step] = [s for s in steps if s.get("name") == "Clean stale compile artifacts"]
open(sys.argv[2], "w").write(step["run"])
PY

mkdir -p "$TMPDIR/bin"
printf '#!/bin/sh\nexit 0\n' >"$TMPDIR/bin/rebar3"
chmod +x "$TMPDIR/bin/rebar3"

# run NAME EXACT_HIT [LOCK]: a project with a cached plugin and dep, cleaned
run() {
    local dir="$TMPDIR/$1"
    mkdir -p "$dir/_build/default/plugins/rebar3_nova" "$dir/_build/default/lib/cowlib"
    [ -n "${3:-}" ] && touch "$dir/rebar.lock"
    (cd "$dir" && PATH="$TMPDIR/bin:$PATH" ACTION_PATH="$ROOT" EXACT_HIT="$2" \
        bash -e -o pipefail "$TMPDIR/step.sh" >/dev/null 2>&1)
    echo "$dir"
}

echo "=== setup clean step ==="

dir=$(run exact true lock)
assert "an exact cache hit keeps the plugins" test -d "$dir/_build/default/plugins/rebar3_nova"
assert "an exact cache hit keeps locked deps" test -d "$dir/_build/default/lib/cowlib"

dir=$(run prefix false lock)
assert "a restore-keys hit drops the plugins" test ! -e "$dir/_build/default/plugins/rebar3_nova"
assert "a restore-keys hit keeps locked deps" test -d "$dir/_build/default/lib/cowlib"

dir=$(run miss "" lock)
assert "no cache-hit output drops the plugins" test ! -e "$dir/_build/default/plugins/rebar3_nova"

dir=$(run unlocked true)
assert "without rebar.lock the deps are refetched even on an exact hit" test ! -e "$dir/_build/default/lib/cowlib"

echo ""
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
