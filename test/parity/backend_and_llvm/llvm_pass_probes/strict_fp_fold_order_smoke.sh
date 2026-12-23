#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# -fstrict-fp folds floats in the order of their source, so sums, products and largest values
# equal those of the written loops bit for bit. A default build may use eight lanes.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
SOURCE="$ROOT/test/repro/code_generation/aggregates_and_calls/strict_fp_fold_order.elisa"
compile() { ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" "$@"; }
fail() { echo "strict fp fold order smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O3; do
  compile "$level" -fstrict-fp -emit exe -o "$WORK/strict" "$SOURCE"
  "$WORK/strict" || fail "at $level a fold over $(($? - 1)) items differs from its loop"
done
# The program can tell the two orders apart: the lanes of a default build give other last bits.
compile -O3 -emit exe -o "$WORK/default" "$SOURCE"
! "$WORK/default" || fail "a default build folds in source order, so this test shows nothing"

echo "strict fp fold order smoke OK"
