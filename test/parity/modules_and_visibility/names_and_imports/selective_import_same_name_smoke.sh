#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `from Module import name` binds a bare call to that module's function even when another
# module declares the same name, and inside static-if arms only the selected arm's import
# counts. Stage1 must build the program and agree with Stage0 at O0 and O2.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCE="$ROOT/test/repro/modules_and_visibility/imports_and_aliases/selective_import_same_name.elisa"
EXPECTED=12
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

[[ -x "$STAGE0" ]] || { echo "selective import smoke FAIL: no stage0" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "selective import smoke FAIL: no stage1" >&2; exit 1; }
[[ -f "$RUNTIME" ]] || { echo "selective import smoke FAIL: no runtime object" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-selective-import.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for optimization in O0 O2; do
    "$STAGE0" -emit obj "-$optimization" -o "$WORK/stage0-$optimization.o" "$SOURCE" >/dev/null
    clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS \
      -o "$WORK/stage0-$optimization" "$WORK/stage0-$optimization.o" "$RUNTIME"
    ELISA_STAGE1_BIN="$STAGE1" \
      bash "$ROOT/scripts/elisac_stage1.sh" "-$optimization" -o "$WORK/stage1-$optimization.o" "$SOURCE" >/dev/null
    clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS \
      -o "$WORK/stage1-$optimization" "$WORK/stage1-$optimization.o" "$RUNTIME"
    set +e
    "$WORK/stage0-$optimization"
    stage0_rc=$?
    "$WORK/stage1-$optimization"
    stage1_rc=$?
    set -e
    [[ "$stage0_rc" -eq "$EXPECTED" ]] || { echo "selective import smoke FAIL ($optimization): stage0 returned $stage0_rc, expected $EXPECTED" >&2; exit 1; }
    [[ "$stage1_rc" -eq "$EXPECTED" ]] || { echo "selective import smoke FAIL ($optimization): stage1 returned $stage1_rc, expected $EXPECTED" >&2; exit 1; }
done

echo "selective import smoke OK: bare calls reach the imported module's function at O0/O2"
