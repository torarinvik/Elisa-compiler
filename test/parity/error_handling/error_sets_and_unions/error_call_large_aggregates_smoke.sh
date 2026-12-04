#!/usr/bin/env bash
# A struct that the call ABI passes through memory reaches a fallible function through
# `try` and `catch` the way it reaches a plain function: as a by-value argument (also
# nested in a larger struct and through a fallible generic), as the success value and in
# an error payload. The fixture checks every result itself and exits with the number of
# the first check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/error_calls_and_families/error_call_large_aggregates.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-error-call-large-aggregates.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "error_call_large_aggregates_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
echo 'error-call large aggregates smoke OK'
