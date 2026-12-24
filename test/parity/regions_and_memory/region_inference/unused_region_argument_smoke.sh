#!/usr/bin/env bash
# A region in a signature that only ties the result to an argument costs its caller nothing: the
# caller makes no region for a function that never reads the parameter, also where the function
# hands it on. Where the function does allocate in it, the caller keeps its region.
#
# Usage: test/parity/regions_and_memory/region_inference/unused_region_argument_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/unused-region-argument.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "unused region argument smoke FAIL: $1" >&2; exit 1; }

cat > "$work/ties.elisa" <<'ELISA'
include "std:elisacore_runtime_prelude.elisa"
struct Book:
    values: mutable darray[i64]
    width: usize
@inline(never)
def key[@r](book: Book& @r, place: usize) -> view[i64] @r can[Abort.Panic]:
    book.values[place * book.width:(place + 1) * book.width]
@inline(never)
def handed_on[@r](book: Book& @r, place: usize) -> view[i64] @r can[Abort.Panic]:
    key(book, place + 1)
@inline(never)
def grown[@r](values: mutable darray[i64]& @r, count: i64) -> view[i64] @r can[Abort.Panic, Memory.Allocate]:
    for number in 0..<count |values|:
        values.push(number)
    values[0:values.count]
@inline(never)
def reads_key(book: Book&) -> i64 can[Abort.Panic]:
    (sum + key(book, place)[0] for place in 0..<3.usize() with sum: i64 = 0)
@inline(never)
def reads_handed_on(book: Book&) -> i64 can[Abort.Panic]:
    (sum + handed_on(book, place)[0] for place in 0..<2.usize() with sum: i64 = 0)
@inline(never)
def reads_grown() -> i64 can[Abort.Panic, Memory.Allocate]:
    values: mutable darray[i64] = []
    kept: view[i64] = grown(&values, 1000)
    kept[999]
def main() -> i32:
    book = Book{values: [1, 2, 3], width: 1.usize()}
    (reads_key(&book) + reads_handed_on(&book) + reads_grown() - 1010).i32()
ELISA

# Counts the lines of FUNCTION in the module FILE that hold WORDS.
lines_of() { awk -v name="@$2(" 'index($0, "define") == 1 && index($0, name) { inside = 1 } inside { print } /^}/ { inside = 0 }' "$1" | grep -c "$3" || true; }

"$ELISAC" -O2 -emit llvm -o "$work/ties.ll" "$work/ties.elisa" > "$work/said" 2>&1 || fail "$(grep -v warning: "$work/said" | head -3)"
for reader in reads_key reads_handed_on; do
    [[ "$(lines_of "$work/ties.ll" "$reader" 'call ')" -gt 0 ]] || fail "$reader is not in the module"
    [[ "$(lines_of "$work/ties.ll" "$reader" 'arena_free\|elisa.auto.region')" == 0 ]] || fail "$reader makes a region that nothing uses"
done
[[ "$(lines_of "$work/ties.ll" reads_grown 'arena_free')" -gt 0 ]] || fail 'reads_grown lost the region its values lie in'
for level in O0 O2; do
    "$ELISAC" "-$level" -emit exe -o "$work/ties-$level" "$work/ties.elisa" > "$work/said" 2>&1 || fail "$level: $(grep -v warning: "$work/said" | head -3)"
    status=0; "$work/ties-$level" || status=$?
    [[ "$status" == 0 ]] || fail "$level: exit $status"
done
echo 'unused region argument smoke OK'
