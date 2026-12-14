#!/usr/bin/env bash
# A fold comprehension as a struct literal's field value: its `with total: T = start` holds an
# `=` inside parentheses, which must not make `Name{...}` read as a record update. A record
# update `value{field = new}` still parses as one.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fold-field.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "fold field smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

cat >"$WORK/fold_field.elisa" <<'ELISA'
include "std:collections.elisa"

struct Totals:
    sum: i64
    largest: i64

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    values: darray[i64] = [3, 4, 9]
    made: Totals = Totals{sum: (total + value for value in values with total: i64 = 0), largest: (value if value > most else most for value in values with most: i64 = 0)}
    updated: Totals = made{largest = made.largest + 1}
    updated.sum * 100 + updated.largest
ELISA
"$STAGE1" -emit exe -o "$WORK/fold_field" "$WORK/fold_field.elisa" >"$WORK/fold_field.log" 2>&1 || { cat "$WORK/fold_field.log" >&2; fail "a fold comprehension as a field value did not compile"; }
set +e
"$WORK/fold_field"
status=$?
set -e
# 16 * 100 + 10 = 1610, of which the exit status keeps 1610 mod 256 = 74.
[[ $status -eq 74 ]] || fail "the folded fields and the update exited $status, not 74"
echo "fold field smoke OK"
