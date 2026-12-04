#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
if [ ! -x "$ELISACORE_BIN" ] || [ ! -x "$LLVM_CONFIG" ]; then
    echo "easm_template_patch_smoke FAIL: stage0 compiler or llvm-config not found" >&2
    exit 1
fi
mkdir -p "$ROOT/build"
if ! "$ELISACORE_BIN" -emit obj -O2 -o "$ROOT/build/easm_template_patch_smoke.o" "$ROOT/test/breadth/easm/code_generation/easm_template_patch_smoke.elisa" 2>"$ROOT/build/easm_template_patch_smoke.log"; then
    echo "easm_template_patch_smoke FAILED: stage1 template patch test did not compile"
    sed -n '1,20p' "$ROOT/build/easm_template_patch_smoke.log"
    exit 1
fi
# The OPTIONAL hooks a real link resolves to the compiler's weak fallbacks.
# Without them this link fails outright on _elisa_profile_* (the arena calls
# the profiler ABI unconditionally), which is what kept this gate red.
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$ROOT/build" "$ROOT"
if ! "$CLANG" -o "$ROOT/build/easm_template_patch_smoke" "$ROOT/build/easm_template_patch_smoke.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -L"$("$LLVM_CONFIG" --libdir)" $ELISA_LLVM_LIBS $ELISA_LINK_EXE_FLAGS -Wl,-rpath,"$("$LLVM_CONFIG" --libdir)"; then
    echo "easm_template_patch_smoke FAILED: could not link patch test"
    exit 1
fi
set +e
"$ROOT/build/easm_template_patch_smoke"
status=$?
set -e
if [ "$status" -eq 42 ]; then
    echo "easm_template_patch_smoke OK"
else
    echo "easm_template_patch_smoke FAILED: expected exit 42, got $status"
    exit 1
fi
