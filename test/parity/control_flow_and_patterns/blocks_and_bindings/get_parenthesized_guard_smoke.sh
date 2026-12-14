#!/usr/bin/env bash
# `get (EXPR) else ...` takes a parenthesized guard, such as a call with a `can` clause; the
# parser used to read `get (` as a call of a function named `get`, which still parses as one.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/get_parenthesized_guard.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-get-parenthesized.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -Wnever-leak=strict -emit exe "$level" -o "$WORK/probe" "$SOURCE" >"$WORK/build.out" 2>&1 \
        || { echo "get_parenthesized_guard_smoke FAIL: $level build: $(cat "$WORK/build.out")" >&2; exit 1; }
    "$WORK/probe" || { echo "get_parenthesized_guard_smoke FAIL: $level check $?" >&2; exit 1; }
done
echo 'get parenthesized guard smoke OK'
