#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
if [ ! -x "$ELISACORE_BIN" ] || [ ! -x "$LLVM_CONFIG" ]; then
    echo "easm_native_driver_smoke FAIL: stage0 compiler or llvm-config not found" >&2
    exit 1
fi
mkdir -p "$ROOT/build"
source "$ROOT/test/parity/shared/stage0_resumable.sh"
if ! stage0_until_complete "$ELISACORE_BIN" -emit obj -O2 -o "$ROOT/build/easm_native_driver.o" "$ROOT/test/breadth/easm_native_driver.elisa" 2>"$ROOT/build/easm_native_driver.log"; then
    echo "easm_native_driver_smoke FAILED: stage1 driver did not compile"
    sed -n '1,20p' "$ROOT/build/easm_native_driver.log"
    exit 1
fi
# The OPTIONAL hooks a real link resolves to the compiler's weak fallbacks.
# Without them this link fails outright on _elisa_profile_* (the arena calls
# the profiler ABI unconditionally), which is what kept this gate red.
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$ROOT/build" "$ROOT"
if ! clang -o "$ROOT/build/easm_native_driver" "$ROOT/build/easm_native_driver.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -L"$("$LLVM_CONFIG" --libdir)" $ELISA_LLVM_LIBS $ELISA_LINK_EXE_FLAGS -Wl,-rpath,"$("$LLVM_CONFIG" --libdir)"; then
    echo "easm_native_driver_smoke FAILED: could not link stage1 driver"
    exit 1
fi
assembly=$(printf 'module native\ntarget x86_64\nexport def finish() -> void abi c:\n    ret\n' | "$ROOT/build/easm_native_driver")
case "$assembly" in
    *".globl finish"*"finish:"*"ret"*) echo "easm_native_driver_smoke OK" ;;
    *) echo "easm_native_driver_smoke FAILED: unexpected assembly"; printf '%s\n' "$assembly"; exit 1 ;;
esac
