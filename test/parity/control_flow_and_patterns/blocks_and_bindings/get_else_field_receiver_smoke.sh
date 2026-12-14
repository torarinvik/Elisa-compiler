#!/usr/bin/env bash
# A field read on a `get ... else` expression, such as `(get names else return 0).count`, has
# the optional's payload type as its receiver; the back end used to decline it.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/get_else_field_receiver.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-get-else-field.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -Wnever-leak=strict -emit exe "$level" -o "$WORK/probe" "$SOURCE" >"$WORK/build.out" 2>&1 \
        || { echo "get_else_field_receiver_smoke FAIL: $level build: $(cat "$WORK/build.out")" >&2; exit 1; }
    "$WORK/probe" || { echo "get_else_field_receiver_smoke FAIL: $level check $?" >&2; exit 1; }
done
echo 'get-else field receiver smoke OK'
