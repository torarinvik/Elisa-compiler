#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Linear values moved in the blocks that end a block assignment. A loop whose accumulator
# starts from a moved linear value consumes that value whether the loop is a declaration's
# start value or the last expression of a block assignment (loop_tails.elisa, returns 8). A
# conditional or `match` with block branches as the last expression runs one branch, whose
# statements move values on that branch's path only (branch_tails.elisa, returns 6). Both
# compilers must accept each program, under -Wnever-leak=strict for Stage1, and each must
# return its status when a runtime object is there to link it with.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/linear_block_tails"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/linear-block-tail.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "linear block tail smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Builds FIXTURE with both compilers and runs each build, which must return EXPECTED.
check_fixture() {
    local name="$1" expected="$2" fixture="$FIXTURES/$1.elisa" compiler status
    ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj -O0 -o "$WORK/$name.stage0.o" "$fixture" >"$WORK/$name.stage0.log" 2>&1 || {
        cat "$WORK/$name.stage0.log" >&2
        fail "stage0 refused $name"
    }
    "$STAGE1" -Wnever-leak=strict -emit obj -O0 -o "$WORK/$name.stage1.o" "$fixture" >"$WORK/$name.stage1.log" 2>&1 || {
        cat "$WORK/$name.stage1.log" >&2
        fail "stage1 refused $name"
    }
    if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
        for compiler in stage0 stage1; do
            "$CLANG" -o "$WORK/$name.$compiler" "$WORK/$name.$compiler.o" "$RUNTIME" || fail "$compiler: $name does not link"
            status=0
            "$WORK/$name.$compiler" || status=$?
            [[ "$status" == "$expected" ]] || fail "$compiler: $name returned $status, not $expected"
        done
    else
        echo "  no runtime object to link: $name was not run"
    fi
}

check_fixture loop_tails 8
check_fixture branch_tails 6
echo "linear block tail smoke OK"
