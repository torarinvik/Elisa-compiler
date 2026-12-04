#!/usr/bin/env bash
# A catch arm binder named like a parameter or local the caught call reads compiles (it
# used to crash the checker) and means the binder inside its arm only. The fixture checks
# every result itself and exits with the number of the first check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/catch_aliases_and_branches/catch_binder_shadows_name.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-catch-binder-shadows-name.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "catch_binder_shadows_name_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
echo 'catch binder shadows name smoke OK'
