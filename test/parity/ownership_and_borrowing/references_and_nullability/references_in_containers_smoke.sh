#!/usr/bin/env bash
# What a reference in a view, an array or a list leads to is read and written where it is, and not
# where the reference is kept.
#
# Usage: test/parity/ownership_and_borrowing/references_and_nullability/references_in_containers_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/references-in-containers.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "references in containers smoke FAIL: $1" >&2; exit 1; }

# program PARAMETER MADE ARGUMENT THING: PARAMETER is how `form` takes the container, MADE and
# ARGUMENT are how it is made and passed, and THING is the element in it.
program() {
  cat <<PROGRAM
struct Inner:
    count: mutable i64
    other: mutable i64

struct Thing:
    first: mutable i64
    name: mutable i64
    inner: mutable Inner
    list: mutable darray[i64]
    room: mutable i64[3]

def thing(name: i64) -> Thing can[Memory.Allocate]:
    Thing{first: 1, name: name, inner: Inner{count: 3, other: 4}, list: [5, 6, 7], room: [1, 2, 3]}

def total(list: darray[i64]&) -> i64:
    for item in list |found: i64 = 0| -> found:
        found <- found + item

# The number of the first form that is wrong, or 0.
def form($1) -> i64 can[Memory.Allocate, Abort.Panic]:
    return 1 if $4.name != 2 or $4.inner.other != 4 or $4.room[2] != 3
    return 2 if $4.list.count != 3 or $4.list[1] != 6
    found: i64 =
        for item in $4.list |found: i64 = 0| -> found:
            found <- found + item
    return 3 if found != 18 or total(&$4.list) != 18
    larger: darray[i64] = [item * 2 for item in $4.list if item > 5]
    return 4 if larger.count != 2 or larger[1] != 14
    part: view[i64] = $4.list[1:]
    return 5 if part.len != 2 or part[1] != 7
    $4.name <- 9
    $4.name += 1
    $4.inner.other <- 11
    $4.inner.other += 1
    $4.room[1] <- 13
    $4.list[1] <- 14
    $4.list[1] += 1
    return 6 if $4.name != 10 or $4.inner.other != 12 or $4.room[1] != 13 or $4.list[1] != 15
    $4.inner <- Inner{count: 16, other: 17}
    return 7 if $4.list.pop() != 7
    0

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        none: mutable Thing = thing(0)
        one: mutable Thing = thing(2)
        $2
        wrong: i64 = form($3)
        return wrong if wrong != 0
        return 21 if one.name != 10 or one.inner.count != 16 or one.inner.other != 17
        return 22 if one.room[1] != 13 or one.list.count != 2 or one.list[1] != 15 or one.first != 1
        return 23 if none.name != 0 or none.inner.other != 4 or none.list.count != 3 or none.first != 1
        0
PROGRAM
}

# reaches NAME PARAMETER MADE ARGUMENT THING
reaches() {
  program "$2" "$3" "$4" "$5" > "$work/$1.elisa"
  for level in -O0 -O2; do
    "$ELISAC" $level -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/log" 2>&1 ||
      { grep -v warning: "$work/log" >&2; fail "$1 is refused at $level"; }
    result=0; "$work/$1" || result=$?
    [ "$result" = 0 ] || fail "$1 is wrong at $level, in form $result"
  done
}
reaches view 'all: view[mutable Thing&]' 'all: mutable Thing&[2] = [&none, &one]' 'all[:]' 'all[1]'
reaches array 'all: mutable Thing&[2]&' 'all: mutable Thing&[2] = [&none, &one]' '&all' 'all[1]'
reaches list 'all: darray[mutable Thing&]' 'all: darray[mutable Thing&] = [&none, &one]' 'all' 'all[1]'
reaches tuple 'pair: (count: i64, thing: mutable Thing&)' 'pair: (count: i64, thing: mutable Thing&) = (3, &one)' 'pair' 'pair.thing'
echo "references in containers smoke PASS"
