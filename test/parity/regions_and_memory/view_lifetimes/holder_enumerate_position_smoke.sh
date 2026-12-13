#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The position and element that a builtin `enumerate()` yields have the facts of a counter and
# of iterating the receiver. The holder-view store check used to give both bindings the facts of
# the enumerating call, and rejected indexing a caller's darray with them as a region escape.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/string_views/relocation_and_region_ties/holder_enumerate_position.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/enumerated" "$FIXTURE"
status=0
"$WORK/enumerated" || status=$?
[ "$status" -eq 6 ] || { echo "holder enumerate position smoke FAIL: exited $status, expected 6" >&2; exit 1; }

echo "holder enumerate position smoke OK"
