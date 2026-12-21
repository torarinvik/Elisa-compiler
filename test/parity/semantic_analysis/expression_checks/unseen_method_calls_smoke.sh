#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `value.method()` reaches a free function only where the calling module sees it: its own, one
# of a module around it, or one an import brings in. Stage1 found a namesake in any module of
# the program. Both compilers refuse each call in
# test/parity/fixtures/unseen_methods/refused.elisa in the same words, and accept each one in
# accepted.elisa, which Stage1 builds and runs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/unseen_methods"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/unseen-methods.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "unseen method calls smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

cat >"$WORK/refused.expected" <<'TEXT'
refused.elisa:14:17-18: struct "Pair" has no field "grown"
refused.elisa:17:9-10: struct "Pair" has no field "grown"
TEXT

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
    ! analyze refused "$compiler" || fail "$compiler accepted a method of a module the caller does not see"
    grep -v 'warning:' "$WORK/refused.$compiler.log" | grep -o 'refused\.elisa:.*' | LC_ALL=C sort >"$WORK/refused.$compiler.errors" || true
    cmp -s "$WORK/refused.$compiler.errors" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each call in the expected words"
    }
    analyze accepted "$compiler" || fail "$compiler refused a method its caller sees"
done

"$STAGE1" -O0 -emit exe -o "$WORK/accepted" "$FIXTURES/accepted.elisa" >"$WORK/accepted.build.log" 2>&1 || fail "stage1 did not build the accepted calls"
"$WORK/accepted" || fail "the accepted calls do not return what their functions compute"

echo "unseen method calls smoke OK"
