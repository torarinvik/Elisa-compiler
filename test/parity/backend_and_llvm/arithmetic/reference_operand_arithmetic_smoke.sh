#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An operator between two references computes on what they refer to, byte references
# included: only an integer offset beside a byte pointer moves an address. Stage1 once took
# the right-hand `u8&` of `left - right` as an offset from the left-hand address, and ordered
# two references to numbers by address.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
SOURCE="$ROOT/test/repro/code_generation/reference_operands/reference_operand_arithmetic.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-reference-operands.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
compilers=("$STAGE1")
[[ ! -x "$STAGE0" ]] || compilers+=("$STAGE0")
for compiler in "${compilers[@]}"; do
    for level in 0 2; do
        "$compiler" -emit obj "-O$level" -o "$WORK/program.o" "$SOURCE"
        "${ELISA_CLANG:-clang}" -fno-builtin -o "$WORK/program" "$WORK/program.o" "$RUNTIME" "$ROOT/scripts/pymodule_runtime_fallback.c" "$ROOT/test/parity/profile_hooks.c"
        set +e
        "$WORK/program"
        status=$?
        set -e
        [[ "$status" == 0 ]] || { echo "check $status of reference_operand_arithmetic.elisa failed at O$level with $compiler" >&2; exit 1; }
    done
done
# Two references never make an address computation, so those functions hold no GEP.
"$STAGE1" -emit llvm -O0 -o "$WORK/program.ll" "$SOURCE"
for function in byte_difference byte_sum optional_difference holder_difference; do
    if awk -v name="@$function(" '/^define /{ inside = index($0, name) > 0 } inside' "$WORK/program.ll" | grep -q 'getelementptr i8'; then
        echo "$function moves an address instead of reading through its references" >&2
        exit 1
    fi
done
# The place beside a byte is a byte or an address, and never the value of another type.
for wanted in bool i64 f64; do
    printf 'def beside(base: u8&) -> %s:\n    can Unsafe.PointerArithmetic:\n        held: %s = base + 1\n        return held\n\ndef main() -> i32:\n    0\n' "$wanted" "$wanted" > "$WORK/wanted.elisa"
    if "$STAGE1" -emit obj -O0 -o "$WORK/wanted.o" "$WORK/wanted.elisa" > "$WORK/wanted.said" 2>&1; then
        echo "the address beside a byte was taken for a $wanted" >&2
        exit 1
    fi
done
echo 'reference operand arithmetic smoke OK: reference pairs and their ordering, mixed operands, optional and field references at O0/O2'
