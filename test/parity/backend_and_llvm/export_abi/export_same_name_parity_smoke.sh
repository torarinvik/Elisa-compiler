#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking/export_same_name.elisa"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

"$STAGE0" -emit llvm -o "$WORK/stage0.ll" "$FIXTURE"
"$STAGE1" -emit llvm -o "$WORK/stage1.ll" "$FIXTURE"

for ir in "$WORK/stage0.ll" "$WORK/stage1.ll"; do
    # Scalar same-name exports are the implementation itself, not a recursive wrapper.
    test "$(rg -c '^define i32 @add\(i32' "$ir")" -eq 1
    must_fail rg -q 'call i32 @add\(i32 %0, i32 %1\)' "$ir"

    # Small aggregate values use the C ABI integer carrier while the implementation keeps
    # Elisa's aggregate signature under a collision-free `.impl` symbol.
    rg -q '^define i32 @vec2_sum\.impl\(%Vec2' "$ir"
    rg -q '^define i32 @vec2_sum\(i64' "$ir"
    rg -q '^define %Vec2 @make_vec2\.impl\(' "$ir"
    rg -q '^define i64 @make_vec2\(' "$ir"

    # A same-name global is one definition, never a self-alias.
    test "$(rg -c '^@MAGIC = global' "$ir")" -eq 1
    must_fail rg -q '^@MAGIC\.[0-9]+ = alias' "$ir"
done

if command -v opt >/dev/null 2>&1; then
    opt -passes=verify "$WORK/stage0.ll" -disable-output
    opt -passes=verify "$WORK/stage1.ll" -disable-output
elif [ -x $ELISA_LLVM_BIN_DIR/opt ]; then
    "${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}" -passes=verify "$WORK/stage0.ll" -disable-output
    "${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}" -passes=verify "$WORK/stage1.ll" -disable-output
fi

echo "same-name export parity OK"
