#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A call that breaks its callee's `requires` with a constant is refused wherever it stands,
# also as the receiver of a method call (`above(3).i32()`), and a constant that comes from a
# struct literal makes the call violated, not merely unproved. Both compilers refuse each call
# in test/parity/fixtures/violated_receiver_preconditions/refused.elisa on the same lines and
# accept accepted.elisa, which Stage1 builds and runs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/violated_receiver_preconditions"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/violated-receivers.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "violated receiver preconditions smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

printf '%s\n' '15 above' '19 level_above' >"$WORK/refused.expected"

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
    ! analyze refused "$compiler" || fail "$compiler accepted a call that breaks its callee's requires"
    grep 'is violated' "$WORK/refused.$compiler.log" | sed -E 's/.*refused\.elisa:([0-9]+)[^"]*"([^"]*)".*/\1 \2/' | LC_ALL=C sort -u >"$WORK/refused.$compiler.calls" || true
    cmp -s "$WORK/refused.$compiler.calls" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.calls" >&2 || true
        fail "$compiler does not refuse each violating call on its line"
    }
    analyze accepted "$compiler" || fail "$compiler refused a call that meets its callee's requires"
done

"$STAGE1" -O0 -emit exe -o "$WORK/accepted" "$FIXTURES/accepted.elisa" >"$WORK/accepted.build.log" 2>&1 || fail "stage1 did not build the accepted calls"
"$WORK/accepted" || fail "the accepted calls do not return what their callees compute"

echo "violated receiver preconditions smoke OK"
