#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A loop whose accumulator starts from a moved linear value consumes that value whether the
# loop is a declaration's start value or the last expression of a block assignment
# (test/parity/fixtures/linear_block_tails/loop_tails.elisa). Both compilers must accept the
# program, under -Wnever-leak=strict for Stage1, and it must return 8 when a runtime object is
# there to link it with.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURE="$ROOT/test/parity/fixtures/linear_block_tails/loop_tails.elisa"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/linear-block-tail.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "linear block tail smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj -O0 -o "$WORK/stage0.o" "$FIXTURE" >"$WORK/stage0.log" 2>&1 || {
    cat "$WORK/stage0.log" >&2
    fail "stage0 refused the loop tails"
}
"$STAGE1" -Wnever-leak=strict -emit obj -O0 -o "$WORK/stage1.o" "$FIXTURE" >"$WORK/stage1.log" 2>&1 || {
    cat "$WORK/stage1.log" >&2
    fail "stage1 refused the loop tails"
}
if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
    for compiler in stage0 stage1; do
        "$CLANG" -o "$WORK/$compiler" "$WORK/$compiler.o" "$RUNTIME" || fail "$compiler: the loop tails do not link"
        status=0
        "$WORK/$compiler" || status=$?
        [[ "$status" == 8 ]] || fail "$compiler: the loop tails returned $status, not 8"
    done
else
    echo "  no runtime object to link: the loop tails were not run"
fi
echo "linear block tail smoke OK"
