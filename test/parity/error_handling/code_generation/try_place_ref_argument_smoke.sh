#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A place such as `view.lines[i]` passed to a reference parameter of an error-returning
# function lends its address in every error-call form (`try` statement, `try` value,
# `catch`). Stage1 loaded the place and passed its value, which LLVM's verifier refused.
# The differential suite runs the same program on Stage0.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
FIXTURE="$ROOT/test/differential/cases/enums_optionals_and_errors/try_place_ref_argument.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/program.o" "$FIXTURE"
clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME"
status=0
"$WORK/program" || status=$?
[ "$status" -eq 0 ] || { echo "try place reference argument smoke FAIL: program exited $status" >&2; exit 1; }

echo "try place reference argument smoke OK"
