#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Builtin scalar casts (`row.u32()` on a range-loop counter, `last_row.usize()` on a
# `dict.get(...) is last_row` binder) are values, not calls that may return a caller
# reference, when no function or method in the unit shares the cast's name. The
# holder-view store check used to reject the stores as region escapes.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/string_views/relocation_and_region_ties/holder_cast_of_loop_counter.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/cast" "$FIXTURE"
status=0
"$WORK/cast" || status=$?
[ "$status" -eq 3 ] || { echo "holder cast scalar smoke FAIL: exited $status, expected 3" >&2; exit 1; }

echo "holder cast scalar smoke OK"
