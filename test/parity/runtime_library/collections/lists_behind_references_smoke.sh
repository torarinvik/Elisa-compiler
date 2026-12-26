#!/usr/bin/env bash
# A list that is reached through an element, a field or a tuple part which refers to it is read and
# changed itself. The program ends with the number of the first wrong step.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/collections/sequence_protocols/lists_behind_references.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-lists-behind-references.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "lists behind references smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; fail "no program at $level"; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || fail "exit $status at $level"
done
echo "lists behind references smoke OK"
