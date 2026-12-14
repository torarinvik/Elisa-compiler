#!/usr/bin/env bash
# A comprehension spread into a darray literal, `[...[f(x) for x in xs], ...]`, has no type of
# its own: the backend builds it as the enclosing literal's darray instead of declining the
# function as an "aggregate expression". A filtered comprehension spreads its kept items only.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/spread-comprehension.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "spread comprehension smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

cat >"$WORK/spread.elisa" <<'ELISA'
include "std:collections.elisa"

def doubled(held: view[i64]) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    [value * 2 for value in held]

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    source: darray[i64] = [1, 2, 3]
    held: view[i64] = source[:]
    listed: darray[i64] = [...[value * 3 for value in held if value > 1], ...doubled(held), 5]
    (total + value for value in listed with total: i64 = 0) + listed.count.i64()
ELISA
"$STAGE1" -emit exe -o "$WORK/spread" "$WORK/spread.elisa" >"$WORK/spread.log" 2>&1 || { cat "$WORK/spread.log" >&2; fail "a spread comprehension did not compile"; }
set +e
"$WORK/spread"
status=$?
set -e
# 6 + 9 + 2 + 4 + 6 + 5 = 32 over 6 items: 38.
[[ $status -eq 38 ]] || fail "the spread literal exited $status, not 38"
echo "spread comprehension smoke OK"
