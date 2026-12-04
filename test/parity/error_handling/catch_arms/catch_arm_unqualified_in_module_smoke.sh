#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A catch arm written inside `module Svc` may name Svc's error family without the module
# prefix (`SvcError.Stopped`), as a `raise` there does. The differential suite checks that
# Stage0 accepts and runs the same program.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
FIXTURE="$ROOT/test/differential/cases/enums_optionals_and_errors/catch_arm_unqualified_in_module.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/program.o" "$FIXTURE"
clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME"
status=0
"$WORK/program" || status=$?
[ "$status" -eq 0 ] || { echo "unqualified module catch arm smoke FAIL: program exited $status" >&2; exit 1; }

echo "unqualified module catch arm smoke OK"
