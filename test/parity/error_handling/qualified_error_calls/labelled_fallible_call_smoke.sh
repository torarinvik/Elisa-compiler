#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `try` and `catch` on a fallible call with labelled arguments, `try pick(less: 3, value: 50)`,
# or with omitted defaults: plain and generic, bare, qualified and as a method, in each place
# where an error can be handled. Stage1 must build the programs and agree with Stage0 at O0 and
# O2. Arguments of equal types are included, since a wrong order there still builds.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCES="$ROOT/test/repro/error_handling/labelled_fallible_calls"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

fail() {
  echo "labelled fallible call smoke FAIL: $1" >&2
  exit 1
}

[[ -x "$STAGE0" ]] || fail "no stage0"
[[ -x "$STAGE1" ]] || fail "no stage1"
[[ -f "$RUNTIME" ]] || fail "no runtime object"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-labelled-fallible.XXXXXX")"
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

expect_exit plain_labelled_arguments 64
expect_exit generic_labelled_arguments 65

echo "labelled fallible call smoke OK: try and catch pass labelled arguments as Stage0 does at O0/O2"
