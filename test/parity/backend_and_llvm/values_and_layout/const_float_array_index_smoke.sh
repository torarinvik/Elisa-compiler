#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Stage0/stage1 regression for f64 literals in fixed-array constants.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/enums_and_constants/const_enums/const_float_array_index.elisa"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

"$STAGE0" -emit llvm -o "$TMP_DIR/stage0.ll" "$FIXTURE"
"$STAGE1" -emit llvm -o "$TMP_DIR/stage1.ll" "$FIXTURE"

rg -q 'define (internal )?double @weight\(i64' "$TMP_DIR/stage0.ll"
rg -q 'define (internal )?double @weight\(i64' "$TMP_DIR/stage1.ll"
must_fail rg -q '!elisa\.declined' "$TMP_DIR/stage1.ll"
rg -q '@WEIGHTS = internal constant \[4 x double\]' "$TMP_DIR/stage0.ll"
rg -q '@WEIGHTS = internal constant \[4 x double\]' "$TMP_DIR/stage1.ll"

"$STAGE0" -emit obj -O0 -o "$TMP_DIR/stage0.o" "$FIXTURE" >/dev/null 2>&1
"$STAGE1" -emit obj -O0 -o "$TMP_DIR/stage1.o" "$FIXTURE" >/dev/null 2>&1

# The OPTIONAL hooks a real link resolves to the compiler's weak fallbacks.
# The arena calls the profiler ABI unconditionally, so without them this link
# fails on _elisa_profile_* -- which is what kept this gate red.
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$TMP_DIR" "$ROOT"
cc $ELISA_LINK_EXE_FLAGS "$TMP_DIR/stage0.o" "$RUNTIME" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -o "$TMP_DIR/stage0"
cc $ELISA_LINK_EXE_FLAGS "$TMP_DIR/stage1.o" "$RUNTIME" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -o "$TMP_DIR/stage1"
set +e
"$TMP_DIR/stage0"
stage0_status=$?
"$TMP_DIR/stage1"
stage1_status=$?
set -e
test "$stage0_status" -eq 43
test "$stage1_status" -eq 43

echo "constant float-array index parity OK: stage0 and stage1 return 43"
