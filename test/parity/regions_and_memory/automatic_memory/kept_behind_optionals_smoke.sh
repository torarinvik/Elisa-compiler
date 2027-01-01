#!/usr/bin/env bash
# A value put together where it is stored keeps its lists in the region of the place: in an optional, a
# tuple or an enum, in an element, a field or behind a reference.
#
# Usage: test/parity/regions_and_memory/automatic_memory/kept_behind_optionals_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export ELISA_STAGE1_BIN="${ELISAC:-$ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/kept-behind-optionals.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "kept behind optionals smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit exe -o "$work/program" "$ROOT/test/fixtures/kept_storage/behind_optionals.elisa" \
    > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "the program does not compile at $level"; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "the lists of place $status are gone at $level"
done
echo "kept behind optionals smoke OK"
