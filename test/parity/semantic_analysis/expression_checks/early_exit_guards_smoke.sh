#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An `if` without `else` whose branch always leaves -- by return or by raise, including a
# guard of the form `a or b` -- leaves its negation true for the statements after it. Stage1
# applied a guard only inside its branch and warned that the precondition of `shape` could
# not be proven where Stage0 proves it. Neither compiler warns on
# test/parity/fixtures/early_exit_guards/accepted.elisa, and both still warn on warned.elisa,
# whose guard exits on the other side.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/early_exit_guards"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/early-exit-guards.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "early exit guards smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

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
    analyze accepted "$compiler" || fail "$compiler refused the guarded call"
    ! grep -q 'precondition of "shape"' "$WORK/accepted.$compiler.log" || fail "$compiler did not carry an early exit's negated guard forward"
    # Stage0 refuses an unproven precondition; Stage1 still only warns, so its status is not compared.
    analyze warned "$compiler" || true
    # Stage0 reports the call as violated, Stage1 as unproven; either keeps it from passing silently.
    grep -q 'precondition of "shape"' "$WORK/warned.$compiler.log" || fail "$compiler proved a precondition no guard establishes"
done

echo "early exit guards smoke OK"
