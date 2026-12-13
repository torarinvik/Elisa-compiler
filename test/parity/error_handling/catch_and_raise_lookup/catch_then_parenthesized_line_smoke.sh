#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "catch then parenthesized line smoke: missing Stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-catch-then-paren.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for optimization in 0 2; do
    output="$WORK/catch-then-paren-O$optimization"
    log="$output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$output" "$ROOT/test/repro/error_handling/catch_aliases_and_branches/catch_then_parenthesized_line.elisa" >"$log" 2>&1 || {
        echo "catch then parenthesized line smoke: failed to compile at O$optimization" >&2
        cat "$log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$output" >"$log" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "catch then parenthesized line smoke: check $run_status failed at O$optimization" >&2
        cat "$log" >&2
        exit 1
    }
done

echo "catch then parenthesized line smoke OK: a line after a catch's arms starting with ( is its own statement, at O0/O2"
