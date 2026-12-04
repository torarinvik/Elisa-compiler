#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
if [ ! -x "$ELISACORE_BIN" ] || [ ! -x "$LLVM_CONFIG" ]; then
    echo "easm_memory_provenance_smoke FAIL: stage0 compiler or llvm-config not found" >&2
    exit 1
fi
if ! "$ROOT/test/parity/elisa_assembly/toolchain/easm_project_driver_smoke.sh" >/dev/null 2>&1; then
    echo "easm_memory_provenance_smoke FAILED: project driver could not be built"
    exit 1
fi
mkdir -p "$ROOT/build/provenance_raw" "$ROOT/build/provenance_lea" "$ROOT/build/provenance_typed"
cp "$ROOT/test/fixtures/easm/memory_and_register_checks/provenance_raw_copy.easm" "$ROOT/build/provenance_raw/input.easm"
cp "$ROOT/test/fixtures/easm/memory_and_register_checks/provenance_raw_lea.easm" "$ROOT/build/provenance_lea/input.easm"
cp "$ROOT/test/fixtures/easm/memory_and_register_checks/provenance_typed_copy.easm" "$ROOT/build/provenance_typed/input.easm"
raw=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$ROOT/build/provenance_raw" --driver "$ROOT/build/easm_project_driver" --mode report)
lea=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$ROOT/build/provenance_lea" --driver "$ROOT/build/easm_project_driver" --mode report)
typed=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$ROOT/build/provenance_typed" --driver "$ROOT/build/easm_project_driver" --mode report)
case "$raw" in
    *"Issue raw-memory-base"*) : ;;
    *) echo "easm_memory_provenance_smoke FAILED: copied raw carrier was accepted"; printf '%s\n' "$raw"; exit 1 ;;
esac
case "$lea" in
    *"Issue raw-memory-base"*) : ;;
    *) echo "easm_memory_provenance_smoke FAILED: lea-derived raw carrier was accepted"; printf '%s\n' "$lea"; exit 1 ;;
esac
case "$typed" in
    *"Issue raw-memory-base"*) echo "easm_memory_provenance_smoke FAILED: typed carrier was rejected as raw"; printf '%s\n' "$typed"; exit 1 ;;
    *) echo "easm_memory_provenance_smoke OK" ;;
esac
