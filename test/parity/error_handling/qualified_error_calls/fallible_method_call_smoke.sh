#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `try` and `catch` on a fallible function called as a method, `value.pick(odd)`: plain and
# generic, with one module that has the name and with two, chosen by the receiver among
# overloads, and in each place where an error can be handled. Stage1 must build the programs and
# agree with Stage0 at O0 and O2. Both refuse a `catch` that leaves out an error of the method.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCES="$ROOT/test/repro/error_handling/fallible_method_calls"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

fail() {
  echo "fallible method call smoke FAIL: $1" >&2
  exit 1
}

[[ -x "$STAGE0" ]] || fail "no stage0"
[[ -x "$STAGE1" ]] || fail "no stage1"
[[ -f "$RUNTIME" ]] || fail "no runtime object"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-fallible-method.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# PROGRAM exits with EXPECTED whichever compiler builds it.
expect_exit() {
  local program="$1" expected="$2" source="$SOURCES/$1.elisa" optimization stage status
  for optimization in O0 O2; do
    "$STAGE0" -emit obj "-$optimization" -o "$WORK/stage0.o" "$source" >/dev/null ||
      fail "stage0 refused $program at $optimization"
    ELISA_STAGE1_BIN="$STAGE1" \
      bash "$ROOT/scripts/elisac_stage1.sh" "-$optimization" -o "$WORK/stage1.o" "$source" >/dev/null ||
      fail "stage1 refused $program at $optimization"
    for stage in stage0 stage1; do
      clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS \
        -o "$WORK/$stage" "$WORK/$stage.o" "$RUNTIME"
      status=0
      "$WORK/$stage" || status=$?
      [[ "$status" -eq "$expected" ]] ||
        fail "$program built by $stage at $optimization returned $status, expected $expected"
    done
  done
}

expect_exit one_module_fallible_method 63
expect_exit same_name_fallible_method 63
expect_exit fallible_method_positions 88
expect_exit overloaded_fallible_method 67

for compiler in "$STAGE0" "$STAGE1"; do
  if "$compiler" -emit obj -o "$WORK/incomplete.o" "$SOURCES/incomplete_fallible_method_catch.elisa" >"$WORK/incomplete.txt" 2>&1; then
    fail "$compiler accepted a catch that leaves out an error of the method"
  fi
  grep -qE '\.elisa:16:.*non-exhaustive catch over Problem; missing Problem\.Big' "$WORK/incomplete.txt" || {
    cat "$WORK/incomplete.txt" >&2
    fail "$compiler did not name the missing error"
  }
done

echo "fallible method call smoke OK: try and catch on method calls agree with Stage0 at O0/O2"
