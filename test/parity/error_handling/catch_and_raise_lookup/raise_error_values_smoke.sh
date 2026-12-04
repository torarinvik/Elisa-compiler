#!/usr/bin/env bash
# `raise` takes any value of the error set: a fault a catch arm bound, a parameter or
# local, a plain or generic call result, a conditional, with or without a trailing `if`,
# inside catch arms and outside them. The fixture checks every result itself and
# exits with the number of the first check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/error_union_resolution/raise_error_values.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-raise-error-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "raise_error_values_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
echo 'raise error values smoke OK'
