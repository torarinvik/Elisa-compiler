#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking/export_optional_ref_return.elisa"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

"$STAGE0" -emit llvm "$FIXTURE" >"$WORK/stage0.ll"
"$STAGE1" -emit llvm -o "$WORK/stage1.ll" "$FIXTURE"
"$STAGE0" -emit header -o "$WORK/stage0.h" "$FIXTURE"
"$STAGE1" -emit header -o "$WORK/stage1.h" "$FIXTURE"

rg -q 'define ptr @optional_label\(' "$WORK/stage0.ll"
rg -q 'define ptr @optional_label\(' "$WORK/stage1.ll"
rg -q 'uint8_t \*export_optional_label\(' "$WORK/stage0.h"
rg -q 'uint8_t \*export_optional_label\(' "$WORK/stage1.h"
# Stage0 does not say `const` where a reference is read only.
cmp <(sed 's/const //g' "$WORK/stage0.h") <(sed 's/const //g' "$WORK/stage1.h")

if command -v opt >/dev/null 2>&1; then
    opt -passes=verify "$WORK/stage0.ll" -disable-output
    opt -passes=verify "$WORK/stage1.ll" -disable-output
elif [ -x $ELISA_LLVM_BIN_DIR/opt ]; then
    "${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}" -passes=verify "$WORK/stage0.ll" -disable-output
    "${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}" -passes=verify "$WORK/stage1.ll" -disable-output
fi

echo "optional reference return parity OK"
