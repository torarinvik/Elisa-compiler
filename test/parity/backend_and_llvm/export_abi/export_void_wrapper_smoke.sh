#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking/export_void_wrapper.elisa"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

"$STAGE0" -emit llvm "$FIXTURE" >"$WORK/stage0.ll"
"$STAGE1" -emit llvm -o "$WORK/stage1.ll" "$FIXTURE"

rg -q 'define void @export_void_target\(' "$WORK/stage0.ll"
rg -q 'define void @export_void_target\(' "$WORK/stage1.ll"
rg -q 'define void @export_void_public\(' "$WORK/stage0.ll"
rg -q 'define void @export_void_public\(' "$WORK/stage1.ll"
must_fail rg -q '%export\.call = call void' "$WORK/stage0.ll"
must_fail rg -q '%export\.call = call void' "$WORK/stage1.ll"

if command -v opt >/dev/null 2>&1; then
    opt -passes=verify "$WORK/stage0.ll" -disable-output
    opt -passes=verify "$WORK/stage1.ll" -disable-output
elif [ -x $ELISA_LLVM_BIN_DIR/opt ]; then
    "${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}" -passes=verify "$WORK/stage0.ll" -disable-output
    "${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}" -passes=verify "$WORK/stage1.ll" -disable-output
fi

echo "void export wrapper parity OK"
