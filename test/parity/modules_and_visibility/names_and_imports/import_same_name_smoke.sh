#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `from Module import name` and `using Module` bind a bare call, a method call and a struct
# literal to that module's declaration, generic or not, even when another module declares the same name, and inside
# static-if arms only the selected arm's import counts. Stage1 must build the programs and agree
# with Stage0 at O0 and O2. Both refuse ambiguous imports and incomplete catches.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCES="$ROOT/test/repro/modules_and_visibility/import_same_name"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

[[ -x "$STAGE0" ]] || { echo "same-name import smoke FAIL: no stage0" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "same-name import smoke FAIL: no stage1" >&2; exit 1; }
[[ -f "$RUNTIME" ]] || { echo "same-name import smoke FAIL: no runtime object" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-same-name-import.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# PROGRAM exits with EXPECTED whichever compiler builds it, or with STAGE0_EXPECTED where Stage0
# is known to give another answer.
expect_exit() {
  local program="$1" expected="$2" source="${3:-$SOURCES}/$1.elisa" stage0_expected="${4:-$2}" optimization stage0_rc stage1_rc
  for optimization in O0 O2; do
      "$STAGE0" -emit obj "-$optimization" -o "$WORK/stage0-$optimization.o" "$source" >/dev/null
      clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS \
        -o "$WORK/stage0-$optimization" "$WORK/stage0-$optimization.o" "$RUNTIME"
      ELISA_STAGE1_BIN="$STAGE1" \
        bash "$ROOT/scripts/elisac_stage1.sh" "-$optimization" -o "$WORK/stage1-$optimization.o" "$source" >/dev/null
      clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS \
        -o "$WORK/stage1-$optimization" "$WORK/stage1-$optimization.o" "$RUNTIME"
      set +e
      "$WORK/stage0-$optimization"
      stage0_rc=$?
      "$WORK/stage1-$optimization"
      stage1_rc=$?
      set -e
      [[ "$stage0_rc" -eq "$stage0_expected" ]] || { echo "same-name import smoke FAIL ($program $optimization): stage0 returned $stage0_rc, expected $stage0_expected" >&2; exit 1; }
      [[ "$stage1_rc" -eq "$expected" ]] || { echo "same-name import smoke FAIL ($program $optimization): stage1 returned $stage1_rc, expected $expected" >&2; exit 1; }
  done
}

expect_exit selective_import_same_name 12
expect_exit wildcard_import_same_name 10
expect_exit struct_import_same_name 63
expect_exit generic_call_import_same_name 16
expect_exit method_call_import_same_name 16
# Stage0 has no exception for the module's own generic function (docs/language/types_and_control_flow/
# imports.md, "Method calls"): its method call reaches the top level's plain one, which adds 100.
expect_exit method_call_own_module_first 2 "$SOURCES" 101
expect_exit caught_import_same_name 34 "$ROOT/test/repro/modules_and_visibility/imports_and_aliases"
expect_exit private_generic_namesake 34

# Both compilers refuse PROGRAM, and what each prints matches PATTERN.
expect_refusal() {
  local program="$1" pattern="$2" source="${3:-$SOURCES}/$1.elisa" compiler
  for compiler in "$STAGE0" "$STAGE1"; do
      if "$compiler" -emit obj -o "$WORK/ambiguous.o" "$source" >"$WORK/ambiguous.txt" 2>&1; then
          echo "same-name import smoke FAIL: $compiler accepted $program" >&2
          exit 1
      fi
      grep -qE "$pattern" "$WORK/ambiguous.txt" || {
          echo "same-name import smoke FAIL: $compiler did not print the expected diagnostic for $program" >&2
          cat "$WORK/ambiguous.txt" >&2
          exit 1
      }
  done
}

expect_refusal ambiguous_wildcard_call_import '\.elisa:17:.*ambiguous reference "visit"'
expect_refusal ambiguous_generic_call_import '\.elisa:17:.*ambiguous reference "pick"'
expect_refusal ambiguous_method_call_import '\.elisa:17:.*UFCS call "visit" .*is ambiguous'
# Stage1 finds this one only when it lowers the call, and names the call and both functions.
expect_refusal ambiguous_generic_method_import 'UFCS call "pick" .*is ambiguous|\.elisa:18:.*two functions of this name take these arguments equally well'
expect_refusal ambiguous_method_call_of_a_text '\.elisa:17:.*UFCS call "length" .*is ambiguous|\.elisa:17:.*two functions of this name take these arguments equally well'

expect_refusal caught_import_missing_variant '\.elisa:23:.*non-exhaustive catch over Problem; missing Problem\.Even' "$ROOT/test/repro/modules_and_visibility/imports_and_aliases"

echo "same-name import smoke OK: bare and method calls reach the imported module's function at O0/O2; ambiguous calls and incomplete catches are refused"
