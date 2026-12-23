#!/usr/bin/env bash
# An empty `[]` lent to a `darray[T]&` parameter needs no region: semantic accepts it, and the
# backend passes an empty header in a stack slot instead of declining the call as an
# "aggregate expression". A non-empty literal is built in the region of the calling function.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/empty-lent.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "empty literal lent smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

cat >"$WORK/lent.elisa" <<'ELISA'
include "std:collections.elisa"

def total(values: darray[i64]&) -> i64 can[Abort.Panic]:
    (sum + value for value in values with sum: i64 = 0)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    total([]) + 7
ELISA
"$STAGE1" -emit exe -o "$WORK/lent" "$WORK/lent.elisa" >"$WORK/lent.log" 2>&1 || { cat "$WORK/lent.log" >&2; fail "an empty literal lent to a darray reference did not compile"; }
set +e
"$WORK/lent"
status=$?
set -e
[[ $status -eq 7 ]] || fail "total([]) + 7 exited $status, not 7"

cat >"$WORK/filled.elisa" <<'ELISA'
include "std:collections.elisa"

def total(values: darray[i64]&) -> i64 can[Abort.Panic]:
    (sum + value for value in values with sum: i64 = 0)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    total([1, 2])
ELISA
"$STAGE1" -emit exe -o "$WORK/filled" "$WORK/filled.elisa" >"$WORK/filled.log" 2>&1 || { cat "$WORK/filled.log" >&2; fail "a literal lent to a darray reference did not compile"; }
status=0
"$WORK/filled" || status=$?
[[ $status -eq 3 ]] || fail "total([1, 2]) exited $status, not 3"
echo "empty literal lent smoke OK"
