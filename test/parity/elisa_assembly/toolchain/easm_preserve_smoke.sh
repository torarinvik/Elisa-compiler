#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
if [ ! -x "$ELISACORE_BIN" ] || [ ! -x "$LLVM_CONFIG" ]; then
    echo "easm_preserve_smoke FAIL: stage0 compiler or llvm-config not found" >&2
    exit 1
fi
if ! "$ROOT/test/parity/elisa_assembly/toolchain/easm_project_driver_smoke.sh" >/dev/null 2>&1; then
    echo "easm_preserve_smoke FAILED: project driver could not be built"
    exit 1
fi
mkdir -p "$ROOT/build/preserve_bad" "$ROOT/build/preserve_good"
cp "$ROOT/test/fixtures/easm/frames_preservation_and_guards/preserve_bad.easm" "$ROOT/build/preserve_bad/input.easm"
cp "$ROOT/test/fixtures/easm/frames_preservation_and_guards/preserve_good.easm" "$ROOT/build/preserve_good/input.easm"
bad=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$ROOT/build/preserve_bad" --driver "$ROOT/build/easm_project_driver" --mode report)
good=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$ROOT/build/preserve_good" --driver "$ROOT/build/easm_project_driver" --mode report)
case "$bad" in
    *"Issue callee-saved-preservation-unproven"*) : ;;
    *) echo "easm_preserve_smoke FAILED: unproven preservation was accepted"; printf '%s\n' "$bad"; exit 1 ;;
esac
case "$good" in
    *"Issue callee-saved-preservation-unproven"*) echo "easm_preserve_smoke FAILED: save/restore preservation was rejected"; printf '%s\n' "$good"; exit 1 ;;
    *) echo "easm_preserve_smoke OK" ;;
esac
