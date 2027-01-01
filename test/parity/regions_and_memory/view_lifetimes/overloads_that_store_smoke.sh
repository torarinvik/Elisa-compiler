#!/usr/bin/env bash
# One module may have two functions of one name of which only one stores its argument. A call is judged
# by the one that it runs: a local may be lent to the one that reads, and not to the one that stores.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/overloads_that_store_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FIXTURES="$ROOT/test/fixtures/same_named_calls"
export ELISA_STAGE1_BIN="${ELISAC:-$ROOT/bin/elisac-stage1}" ELISA_DIAGNOSTIC_STYLE=plain
work="$(mktemp -d "${TMPDIR:-/tmp}/overloads-that-store.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "overloads that store smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit exe -o "$work/program" "$FIXTURES/accept_overload_store.elisa" \
    > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "a call of the function that reads is refused at $level"; }
  "$work/program" || fail "the program gives a wrong result at $level"
done

! bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$work/refused.o" "$FIXTURES/reject_overload_store.elisa" > "$work/log" 2>&1 ||
  fail "a local is lent to the function that stores it"
places="$(sed -nE 's/^.*reject_overload_store\.elisa:([0-9]+:[0-9-]+): call may store a reference to function-local storage .*/\1/p' "$work/log" | tr '\n' ' ')"
[ "$places" = "23:29-30 26:29-30 " ] || fail "refused at '$places'"
echo "overloads that store smoke OK"
