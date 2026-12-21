#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A call that mutates an `lmut` value is written as a reassignment, wherever it stands. Stage1
# checked only a call that was the whole statement or the whole value, so one inside a sum, a
# method receiver or a condition mutated unseen. Both compilers refuse each call in
# test/parity/fixtures/lmut_nested_mutations/refused.elisa on the same lines, and accept
# accepted.elisa, which Stage1 builds and runs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/lmut_nested_mutations"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/lmut-nested.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "nested lmut mutations smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

printf '%s\n' 11 15 19 22 >"$WORK/refused.expected"

# Runs COMPILER's analysis of the fixture NAME, keeping what it prints in NAME.COMPILER.log.
analyze() {
    local name="$1" compiler="$2"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit semantic "$FIXTURES/$name.elisa" >"$WORK/$name.$compiler.log" 2>&1
    else
        "$STAGE1" -emit check "$FIXTURES/$name.elisa" >"$WORK/$name.$compiler.log" 2>&1
    fi
}

for compiler in stage0 stage1; do
    ! analyze refused "$compiler" || fail "$compiler accepted a mutation that is no reassignment"
    grep 'mutation of `lmut` value "tally" must be a reassignment' "$WORK/refused.$compiler.log" | sed -E 's/.*refused\.elisa:([0-9]+).*/\1/' | sort -n >"$WORK/refused.$compiler.lines" || true
    cmp -s "$WORK/refused.$compiler.lines" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.lines" >&2 || true
        fail "$compiler does not refuse each mutation on its line"
    }
    analyze accepted "$compiler" || fail "$compiler refused a read or a reassignment"
done

"$STAGE1" -O0 -emit exe -o "$WORK/accepted" "$FIXTURES/accepted.elisa" >"$WORK/accepted.build.log" 2>&1 || fail "stage1 did not build the accepted functions"
"$WORK/accepted" || fail "the accepted functions do not count what they were given"

echo "nested lmut mutations smoke OK"
