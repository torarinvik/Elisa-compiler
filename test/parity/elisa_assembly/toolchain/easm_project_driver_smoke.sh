#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
if [ ! -x "$ELISACORE_BIN" ] || [ ! -x "$LLVM_CONFIG" ]; then
    echo "easm_project_driver_smoke FAIL: stage0 compiler or llvm-config not found" >&2
    exit 1
fi
# The driver is built once, fresh and race-free, for every easm smoke that runs it.
if ! REPO_ROOT="$ROOT" bash "$ROOT/test/parity/shared/build_easm_project_driver.sh"; then
    echo "easm_project_driver_smoke FAILED: project driver could not be built"
    exit 1
fi
fixture="$ROOT/build/easm_project_driver_fixture"
rm -rf "$fixture"
mkdir -p "$fixture/deps"
cp "$ROOT/test/fixtures/easm/template_thunk.easm" "$fixture/deps/one.easm"
cp "$ROOT/test/fixtures/easm/template_thunk.easm" "$fixture/deps/two.easm"
report=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$fixture" --driver "$ROOT/build/easm_project_driver" --mode report)
case "$report" in
    *"Modules:"*"Issue duplicate-project-module"*) : ;;
    *) echo "easm_project_driver_smoke FAILED: unexpected report"; printf '%s\n' "$report"; exit 1 ;;
esac
single="$ROOT/build/easm_project_driver_single"
rm -rf "$single"
mkdir -p "$single"
cp "$ROOT/test/fixtures/easm/project_export.easm" "$single/one.easm"
assembly=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$single" --driver "$ROOT/build/easm_project_driver" --mode assembly)
case "$assembly" in
    *".globl"*"finish"*) : ;;
    *) echo "easm_project_driver_smoke FAILED: unexpected native assembly"; printf '%s\n' "$assembly"; exit 1 ;;
esac
invalid="$ROOT/build/easm_project_driver_invalid"
rm -rf "$invalid"
mkdir -p "$invalid"
cp "$ROOT/test/fixtures/easm/lockstep_equivalence/lockstep_invalid_target.easm" "$invalid/invalid.easm"
invalid_report=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$invalid" --driver "$ROOT/build/easm_project_driver" --mode report)
case "$invalid_report" in
    *"Issue missing-capability"*) : ;;
    *) echo "easm_project_driver_smoke FAILED: lockstep target bypassed full verifier"; printf '%s\n' "$invalid_report"; exit 1 ;;
esac
artifact_root="$ROOT/build/easm_project_driver_artifact"
rm -rf "$artifact_root"
mkdir -p "$artifact_root"
cp "$ROOT/test/fixtures/easm/template_thunk.easm" "$artifact_root/template.easm"
cp "$ROOT/test/fixtures/easm/project_export.easm" "$artifact_root/export.easm"
cp "$ROOT/test/fixtures/easm/lockstep_equivalence/lockstep_equiv.easm" "$artifact_root/lockstep.easm"
artifact=$(python3 "$ROOT/scripts/assembly_verification/easm_project_driver.py" "$artifact_root" --driver "$ROOT/build/easm_project_driver" --mode artifact --llvm-mc "${LLVM_MC:-$ELISA_LLVM_BIN_DIR/llvm-mc}" --lockstep-symbolic)
python3 -c 'import json,sys; a=json.loads(sys.argv[1]); assert "template" in a["report"]; assert "finish" in a["assembly"] or ".text" in a["assembly"]; assert a["templates"] and a["templates"][0]["image"]["patches"]' "$artifact" || {
    echo "easm_project_driver_smoke FAILED: template artifact integration was incomplete"
    exit 1
}
python3 -c 'import json,sys; a=json.loads(sys.argv[1]); assert any(r["status"] == "proved" for r in a["lockstep"])' "$artifact" || {
    echo "easm_project_driver_smoke FAILED: lockstep proof was not integrated"
    exit 1
}
echo "easm_project_driver_smoke OK"
