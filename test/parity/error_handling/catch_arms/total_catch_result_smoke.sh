#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `catch` that handles every error, as the last expression of a function that returns a value:
# with an arm that binds a payload, of a stored error union, and of a call whose callee is
# overloaded. Stage1 must build the programs and agree with Stage0 at O0 and O2. Both refuse such
# a `catch` when it leaves out an error or has an arm for one that cannot occur, and name it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCES="$ROOT/test/repro/error_handling/total_catch_results"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

fail() {
  echo "total catch result smoke FAIL: $1" >&2
  exit 1
}

[[ -x "$STAGE0" ]] || fail "no stage0"
[[ -x "$STAGE1" ]] || fail "no stage1"
[[ -f "$RUNTIME" ]] || fail "no runtime object"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-total-catch.XXXXXX")"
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

expect_exit payload_arm_catch 72
expect_exit stored_union_catch 135
expect_exit overloaded_callee_catch 122

# Both compilers refuse PROGRAM with a diagnostic that contains MESSAGE.
expect_refusal() {
  local program="$1" message="$2" compiler
  for compiler in "$STAGE0" "$STAGE1"; do
    if "$compiler" -emit obj -o "$WORK/refused.o" "$SOURCES/$program.elisa" >"$WORK/refused.txt" 2>&1; then
      fail "$compiler accepted $program"
    fi
    grep -qF "$message" "$WORK/refused.txt" || {
      cat "$WORK/refused.txt" >&2
      fail "$compiler did not explain why it refused $program"
    }
  done
}

incomplete="non-exhaustive catch over Problem; missing Problem.Big"
unrelated='catch arm "Problem.Odd" does not match'
expect_refusal incomplete_stored_union_catch "$incomplete"
expect_refusal incomplete_stored_union_statement_catch "$incomplete"
expect_refusal incomplete_overloaded_callee_catch "$incomplete"
expect_refusal incomplete_function_value_catch "$incomplete"
expect_refusal guarded_payload_arm_catch "$incomplete"
expect_refusal unrelated_arm_stored_union_catch "$unrelated"
expect_refusal unrelated_arm_overloaded_callee_catch "$unrelated"

echo "total catch result smoke OK: complete catches return their values at O0/O2, incomplete ones are refused"
