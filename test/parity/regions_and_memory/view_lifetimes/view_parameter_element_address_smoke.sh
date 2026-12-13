#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The address of an element of a view parameter is in storage the caller lent. The borrow check
# counted every by-value parameter as frame storage and refused to return such an address, bare,
# re-typed or inside a record. The address of an element of a view made in the function is
# still refused.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURES="$ROOT/test/repro/string_views/relocation_and_region_ties"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/lent" "$FIXTURES/view_parameter_element_address.elisa"
status=0
"$WORK/lent" || status=$?
[ "$status" -eq 3 ] || { echo "view parameter element address smoke FAIL: exited $status, expected 3" >&2; exit 1; }

if ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/local" "$FIXTURES/view_local_element_address.neg.elisa" > "$WORK/local.log" 2>&1; then
    echo "view parameter element address smoke FAIL: the address of a local view's element was returned" >&2
    exit 1
fi
grep -q "function-local storage" "$WORK/local.log" || { echo "view parameter element address smoke FAIL: unexpected refusal" >&2; sed 's/^/  /' "$WORK/local.log" >&2; exit 1; }

echo "view parameter element address smoke OK"
