#!/usr/bin/env bash
# A fallible generic is caught and tried exactly like a fallible plain function: explicit
# and inferred type arguments, value and void results, catch statements and expressions,
# `try` initializers, and generic callers. The fixture checks every result itself and
# exits with the number of the first check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/error_calls_and_families/generic_error_union_call_sites.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-generic-error-union.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "generic_error_union_call_sites_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
echo 'generic error-union call sites smoke OK'
