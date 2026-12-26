#!/usr/bin/env bash
# A part of a text or of a view behind a reference is a part of what the reference leads to. The
# program ends with the number of the first wrong step.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/string_views/comparison_and_runtime/slices_behind_references.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-slices-behind-references.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "slices behind references smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; fail "no program at $level"; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || fail "exit $status at $level"
done

echo "slices behind references smoke OK"
