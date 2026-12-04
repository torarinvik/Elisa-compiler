#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The std's xoshiro256_uniform, xoshiro256_range_i64 and xoshiro256_shuffle_i64 build and give
# their pinned answers. The differential suite runs the same program on Stage0.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
FIXTURE="$ROOT/test/differential/cases/numbers_and_casts/xoshiro256_range_helpers.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/program.o" "$FIXTURE"
clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME"
status=0
"$WORK/program" || status=$?
[ "$status" -eq 0 ] || { echo "xoshiro256 range helpers smoke FAIL: program exited $status" >&2; exit 1; }

echo "xoshiro256 range helpers smoke OK"
