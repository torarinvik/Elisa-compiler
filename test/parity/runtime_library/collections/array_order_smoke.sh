#!/usr/bin/env bash
# std's algorithms that take a comparison trust their own indices, so a comparison that is no order
# at all may give a wrong answer but must never lead outside the array: one that is always true or
# always false, one that is not transitive, one that goes round and one that says `<=`.
#
# An array's memory is part of a larger block, where valgrind does not see a step past the end. So
# elements that no comparison accepts lie behind every array, and what a sort leaves is counted.
# The same for the two functions that hash text, by its length.
#
# Usage: test/parity/runtime_library/collections/array_order_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/array-order.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cat > "$work/orders.elisa" <<'ELISA'
include "std:elisacore_runtime_prelude.elisa"
include "std:elisacore_runtime_string_hash.elisa"

const FIRST: i64 = 1000000
const BEHIND: usize = 40

# VALUE, which has to be an element of an array and none of those behind it.
def element(value: i64) -> i64 can[Abort.Panic]:
    panic("a comparison was given something from outside the array") if value < FIRST
    value

def ordered(left: i64, right: i64) -> bool can[Abort.Panic]:
    element(left) < element(right)
def not_strict(left: i64, right: i64) -> bool can[Abort.Panic]:
    element(left) <= element(right)
def always(left: i64, right: i64) -> bool can[Abort.Panic]:
    element(left) > 0 and element(right) > 0
def never(left: i64, right: i64) -> bool can[Abort.Panic]:
    element(left) < 0 or element(right) < 0
def scattered(left: i64, right: i64) -> bool can[Abort.Panic]:
    (element(left) * 7919 + element(right) * 104729) / 64 % 2 == 0
def around(left: i64, right: i64) -> bool can[Abort.Panic]:
    (element(left) - element(right) + 3000000) % 3 == 1

# COUNT elements in no order, of KINDS values, with elements behind them that belong to no array.
def elements(count: usize, kinds: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    made: mutable darray[i64] = [FIRST + (place.i64() * 7919 + 13) % kinds for place in 0..<count]
    for _ in 0..<BEHIND |made|:
        made.push(0)
    made.truncate(count)
    made

def sum(values: darray[i64]&) -> i64:
    for value in values |total: i64 = 0| -> total:
        total <- total + value * value

# Whether each function stays inside arrays of COUNT elements with the comparison LESS.
def stays_inside(count: usize, kinds: i64, less: fn(i64, i64) -> bool can[Abort.Panic]) -> bool can[Memory.Allocate, Abort.Panic]:
    values: mutable darray[i64] = elements(count, kinds)
    before: i64 = sum(&values)
    target: i64 = FIRST + kinds / 2
    found: bool = binary_search(values, target, less)
    return false if lower_bound(values, target, less) > count or (found and count == 0)
    return false if (min_element(values, less) == null) != (count == 0) or (max_element(values, less) == null) != (count == 0)
    return false if count < 2 and not is_sorted(values, less)
    reverse(values)
    return false if values.count != count or sum(&values) != before
    sort(values, less)
    values.count == count and sum(&values) == before

def sorts(count: usize, kinds: i64) -> bool can[Memory.Allocate, Abort.Panic]:
    values: mutable darray[i64] = elements(count, kinds)
    sort(values, ordered)
    return false if not is_sorted(values, ordered)
    all place in 0..<count where binary_search(values, values[place], ordered) and values[lower_bound(values, values[place], ordered)] == values[place]

# Whether the hash of the first COUNT bytes of TEXT is that of its bytes, one after another.
def hashes(text: view[u8], count: usize) -> bool can[Abort.Panic]:
    expected: u64 =
        for byte in text[0:count] |hash: u64 = 14695981039346656037| -> hash:
            hash <- (hash ^ byte.u64()) * 1099511628211
    ctx_hash_sview(text[0:count].sview()) == expected and hash_sview(text[0:count].sview()) == expected

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    counts: usize[11] = [0, 1, 2, 3, 15, 16, 17, 18, 33, 1000, 5000]
    kinds: i64[3] = [1, 5, 1000003]
    text: darray[u8] = [(place * 31 % 251).u8() for place in 0..<6000]
    for count in counts:
        return 9 if not hashes(text[:], count)
        for kind in kinds:
            return 1 if not sorts(count, kind)
            return 2 if not stays_inside(count, kind, ordered)
            return 3 if not stays_inside(count, kind, not_strict)
            return 4 if not stays_inside(count, kind, always)
            return 5 if not stays_inside(count, kind, never)
            return 6 if not stays_inside(count, kind, scattered)
            return 7 if not stays_inside(count, kind, around)
    0
ELISA

for level in 0 2; do
    "$ELISAC" "-O$level" -emit exe -o "$work/orders$level" "$work/orders.elisa" > "$work/build" 2>&1 \
        || { grep -v 'warning:' "$work/build" | head -5 >&2; echo "array order smoke FAIL: no program at -O$level" >&2; exit 1; }
    "$work/orders$level" || { echo "array order smoke FAIL: exit $? at -O$level" >&2; exit 1; }
    if command -v valgrind > /dev/null; then
        valgrind --quiet --error-exitcode=99 "$work/orders$level" 2> "$work/valgrind" \
            || { head -12 "$work/valgrind" >&2; echo "array order smoke FAIL: valgrind at -O$level" >&2; exit 1; }
    else
        echo 'array order smoke: SKIPPING valgrind, which is not installed'
    fi
done
echo 'array order smoke OK'
