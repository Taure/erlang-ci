#!/usr/bin/env bash
# Decides whether an elp run produced a result the gate can trust, and writes
# its diagnostics out as clean JSONL for the summary step.
#
# Counting errors in elp's JSON alone fails open: a project elp cannot load
# writes nothing, and nothing has zero errors. elp exits 101 with empty stdout
# on a rebar.config it cannot read, and exits 0 having eqWAlized only its own
# eqwalizer_support modules when the manifest it picks up names no project
# apps. Both passed the gate. So a run counts only on positive evidence:
#
#   eqwalize  exit 0, a "N modules processed" line from --stats, and at least
#             one processed module that is a source file in this repo.
#   lint      exit 0, or elp's own "Errors found" exit with diagnostics to
#             show for it. Anything else is a crash or a load failure.
#
# Every diagnostic line must parse as JSON; a truncated line fails the run.
set -euo pipefail

strip() {
    sed 's/\x1b\[[0-9;]*m//g; s/\r$//' "$@"
}

# JSON diagnostic lines of an elp run, one compact object per line. Fails on a
# line that starts like JSON but does not parse.
diagnostics() {
    local out="$1"
    strip "$out" | { grep '^[[:space:]]*{' || true; } | jq -c .
}

# The N of eqwalize-all --stats' "N modules processed", or nothing. elp
# 2026-10-14 prints the stats on stderr, earlier releases on stdout, so callers
# pass both.
processed_count() {
    strip "$@" | sed -n 's/^[[:space:]]*\([0-9][0-9]*\) modules\{0,1\} processed[[:space:]]*$/\1/p' | tail -1
}

# Module names --list-modules printed, one per line.
listed_modules() {
    strip "$@" | awk '
        /^-+start of modules-+$/ { on = 1; next }
        /modules? processed/ { on = 0 }
        on && NF == 1 { print $1 }
    '
}

# Module names of the .erl files in this repo, outside build output.
project_modules() {
    local root="${1:-.}"
    find "$root" \( -path "$root/_build" -o -path "$root/_checkouts" -o -path "$root/.git" \) -prune \
        -o -type f -name '*.erl' -print |
        sed 's|.*/||; s|\.erl$||' | sort -u
}

stderr_tail() {
    local err="$1"
    if [ -s "$err" ]; then
        echo "elp stderr (last 20 lines):"
        strip "$err" | tail -20 | sed 's/^/  /'
    fi
}

fail() {
    echo "::error::$1"
    return 1
}

check_eqwalize() {
    local out="$1" err="$2" rc="$3" dest="$4" root="${5:-.}"
    if [ "$rc" != 0 ]; then
        stderr_tail "$err"
        fail "elp eqwalize-all exited $rc, so it produced no result. The project probably failed to load; see elp's stderr above."
        return 1
    fi
    if ! diagnostics "$out" > "$dest"; then
        fail "elp eqwalize-all printed a diagnostic line that is not valid JSON. Refusing to count errors from truncated output."
        return 1
    fi
    local processed
    processed=$(processed_count "$out" "$err")
    if [ -z "$processed" ]; then
        stderr_tail "$err"
        fail "elp eqwalize-all printed no \"modules processed\" line, so there is no evidence it analysed anything."
        return 1
    fi
    local ours listed
    listed=$(listed_modules "$out" "$err" | sort -u)
    ours=$(comm -12 <(printf '%s\n' "$listed" | sed '/^$/d') <(project_modules "$root") | sed '/^$/d' | wc -l | tr -d ' ')
    echo "elp eqWAlized $processed module(s), $ours of them from this repo."
    if [ "$ours" -eq 0 ]; then
        if [ "${ELP_ALLOW_EMPTY:-false}" = "true" ]; then
            echo "::warning::elp eqWAlized none of this repo's modules; allow-empty is set, so this passes."
            return 0
        fi
        stderr_tail "$err"
        fail "elp eqWAlized $processed module(s) but none from this repo ($(printf '%s' "$listed" | tr '\n' ' ')). It did not load the project; check rebar.config and the profile in .elp.toml. Set allow-empty: true only if this repo really has no Erlang to check."
        return 1
    fi
}

check_lint() {
    local out="$1" err="$2" rc="$3" dest="$4"
    if ! diagnostics "$out" > "$dest"; then
        stderr_tail "$err"
        fail "elp lint printed a diagnostic line that is not valid JSON. Refusing to count errors from truncated output."
        return 1
    fi
    local unexpected
    unexpected=$(strip "$out" | grep -v '^[[:space:]]*{' | grep -v '^[[:space:]]*$' || true)
    if [ -n "$unexpected" ]; then
        stderr_tail "$err"
        echo "unexpected output:"
        printf '%s\n' "$unexpected" | head -20 | sed 's/^/  /'
        fail "elp lint --format json printed lines that are not diagnostics, so its output cannot be trusted."
        return 1
    fi
    if [ "$rc" = 0 ]; then
        return 0
    fi
    # elp lint exits non-zero, saying "Errors found", whenever it reports any
    # diagnostic. That is a result. A non-zero exit without diagnostics, or with
    # anything else on stderr, is elp failing to run.
    local last
    last=$(strip "$err" | sed '/^[[:space:]]*$/d' | tail -1)
    if [ "$last" = "Errors found" ] && [ -s "$dest" ]; then
        return 0
    fi
    stderr_tail "$err"
    fail "elp lint exited $rc without a lint result. The project probably failed to load; see elp's stderr above."
    return 1
}

main() {
    local mode="${1:-}"
    case "$mode" in
        eqwalize) shift; check_eqwalize "$@" ;;
        lint) shift; check_lint "$@" ;;
        *)
            echo "usage: elp-result.sh eqwalize|lint <stdout> <stderr> <exit-code> <diagnostics-out>" >&2
            return 2
            ;;
    esac
}

# When sourced, export functions only. When run directly, check.
if [ -z "${BASH_SOURCE[0]:-}" ] || [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
