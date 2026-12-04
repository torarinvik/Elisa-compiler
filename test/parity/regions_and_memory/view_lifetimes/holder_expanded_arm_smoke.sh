#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A name bound from an element that `extend` copied out of a comprehension over a
# parameter's payload outlives the function, so storing it through a holder parameter is
# not a region escape. The holder-view store check used to reject the store.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/string_views/relocation_and_region_ties/holder_store_of_expanded_arm.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/expanded" "$FIXTURE"
status=0
"$WORK/expanded" || status=$?
[ "$status" -eq 3 ] || { echo "holder expanded arm smoke FAIL: exited $status, expected 3" >&2; exit 1; }

echo "holder expanded arm smoke OK"
