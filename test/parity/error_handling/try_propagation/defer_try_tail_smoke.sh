#!/usr/bin/env bash
# A function ending in `try g(x)` runs `defer function:` once on both exits, for a scalar and
# for a struct returned through the caller's slot. The fixture checks how often the deferred
# body ran and exits with the number of the first check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/try_expressions/defer_try_tail.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-defer-try-tail.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "defer_try_tail_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
echo 'defer try tail smoke OK'
