#!/usr/bin/env bash
# `found: i64? = room.size` with `size: u8` stored one byte of the eight, so the program read what
# lay in the others before. It ends with the number of the first wrong step.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/ownership_and_borrowing/references_and_optionals/optional_of_narrow_field.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-optional-of-narrow-field.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; echo "optional of narrow field smoke FAIL: no program at $level" >&2; exit 1; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || { echo "optional of narrow field smoke FAIL: exit $status at $level" >&2; exit 1; }
done
echo "optional of narrow field smoke OK"
