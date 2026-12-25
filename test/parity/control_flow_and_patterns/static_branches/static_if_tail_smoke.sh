#!/usr/bin/env bash
# The last value of each branch of a final `static if` is the function's value. The program ends with
# the number of the first wrong step.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/static_if_tail.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-static-if-tail.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; echo "static if tail smoke FAIL: no program at $level" >&2; exit 1; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || { echo "static if tail smoke FAIL: exit $status at $level" >&2; exit 1; }
done
echo "static if tail smoke OK"
