#!/usr/bin/env bash
# A number of 8 or 16 bits, a `bool` and an enum of that width reach C as the numbers they are:
# as arguments in registers and on the stack, in variadic calls, through pointers to functions,
# and as results of exports and callbacks. Status N is the sum of the places in
# narrow_values.elisa that went wrong.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
SOURCES="$ROOT/test/parity/backend_and_llvm/extern_abi"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-narrow-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "narrow values smoke FAIL: $1" >&2; exit 1; }

"${ELISA_CLANG:-clang}" -O2 -c -o "$WORK/c.o" "$SOURCES/narrow_values.c"
for level in -O0 -O2; do
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe "$level" -link "$WORK/c.o" -o "$WORK/narrow$level" "$SOURCES/narrow_values.elisa" >"$WORK/build.log" 2>&1 || {
        grep -v 'warning:' "$WORK/build.log" | head -20 >&2
        fail "the program does not compile at $level"
    }
    status=0
    "$WORK/narrow$level" || status=$?
    [[ "$status" == 0 ]] || fail "status $status at $level"
done

# The marks stand on the declaration and on the call, also where the callee is not known.
bash "$ROOT/scripts/elisac_stage1.sh" -emit llvm -O0 -o "$WORK/narrow.ll" "$SOURCES/narrow_values.elisa" >"$WORK/llvm.log" 2>&1 || fail "no LLVM code"
for mark in 'declare i64 @widen_i8(i8 signext' 'call i64 @widen_i8(i8 signext' 'declare i64 @widen_bool(i1 zeroext' 'call i64 @widen_bool(i1 zeroext' \
    'define.* signext i8 @.*cut_i8' 'define.* zeroext i16 @.*cut_u16' 'call i64 %[^@]*(i8 signext'; do
    grep -Eq "${mark//(/\\(}" "$WORK/narrow.ll" || fail "the LLVM code has no: $mark"
done
echo "narrow values smoke OK"
