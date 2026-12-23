#!/usr/bin/env bash
# What a handler or a lambda adds to a captured place grows where the owner of that place grows,
# whether the capture is a parameter, a field of one, an element, or a part of either, and whether
# the effect is used in the block or in a function called from there. It was once made in the
# region of the function that installs the handler, or of the lambda, and lost when that returned.
# A global that a handler keeps leaves the function with its storage as well.
#
# Usage: test/parity/regions_and_memory/owned_regions/captured_places_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/captured-places.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "captured places smoke FAIL: $1" >&2; exit 1; }

cat > "$work/places.elisa" <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Kept:
    rows: mutable darray[darray[i64]]
    numbers: mutable darray[i64]

struct Holder:
    kept: mutable Kept

struct Outer:
    holder: mutable Holder
    all: mutable darray[Holder]

global mutable all_numbers: darray[i64]
global mutable all_kept: Kept

effect Host:
    def keep(number: i64) -> i64

effect Second:
    def keep_too(number: i64) -> i64

def added(kept: mutable Kept&, number: i64) -> i64 can[Memory.Allocate]:
    kept.rows.push([number, number + 1])
    kept.numbers.push(number)
    number

handler static Keeping(kept: mutable Kept&) for Host:
    def keep(number: i64) -> i64:
        added(kept, number)

handler static KeepingToo(kept: mutable Kept&) for Second:
    def keep_too(number: i64) -> i64:
        added(kept, number)

handler static Numbers(numbers: mutable darray[i64]&) for Host:
    def keep(number: i64) -> i64:
        numbers.push(number)
        number

handler static KeepingRest(kept: mutable Kept&) for Host:
    def keep(number: i64) -> i64:
        added(kept, number + 20)

def every(count: i64) -> void can[Host]:
    for number in 0..<count:
        _ = Host.keep(number)

def deeper(count: i64) -> void can[Host]:
    every(count)

def every_twice(count: i64) -> void can[Host, Second]:
    for number in 0..<count:
        _ = Host.keep(number)
        _ = Second.keep_too(number)

def summed(count: i64, action: fn(i64) -> i64 can[Memory.Allocate, Abort.Panic]) -> i64 can[Memory.Allocate, Abort.Panic]:
    (sum + action(number) for number in 0..<count with sum: i64 = 0)

def of_parameter(kept: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    can Host with Keeping(kept):
        every(30)

def of_field(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    can Host with Keeping(&holder.kept):
        for number in 0..<30:
            _ = Host.keep(number)

def of_array_field(kept: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    can Host with Numbers(&kept.numbers):
        every(30)

def of_field_of_field(outer: mutable Outer&) -> void can[Memory.Allocate, Abort.Panic]:
    can Host with Keeping(&outer.holder.kept):
        deeper(30)

def of_element(all: mutable darray[Kept]&) -> void can[Memory.Allocate, Abort.Panic]:
    can Host with Keeping(&all[0]):
        every(30)

def of_every_element(outer: mutable Outer&) -> void can[Memory.Allocate, Abort.Panic]:
    for place in 0..<outer.all.count |outer|:
        can Host with Keeping(&outer.all[place].kept):
            every(30)

def of_two_owners(first: mutable Holder&, second: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    can Host with Keeping(&first.kept):
        can Second with KeepingToo(&second.kept):
            every_twice(30)

def in_a_region(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    region brief(4096):
        own: mutable darray[i64] = [1, 2]
        own.push(3)
        can Host with Keeping(&holder.kept):
            every(30)

def by_lambda(kept: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    _ = summed(30, fn(number) => added(kept, number))

def by_lambda_field(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    _ = summed(30, fn(number) => added(&holder.kept, number))

def by_lambda_two(first: mutable Holder&, second: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    region brief(4096):
        _ = summed(30, fn(number) => added(&first.kept, number) + added(second, number))

def by_inner_lambda(kept: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    _ = summed(1, fn(once) => summed(30, fn(number) => added(kept, number)))

def empty() -> Kept:
    Kept{rows: [], numbers: []}

def outer_of() -> Outer can[Memory.Allocate]:
    Outer{holder: Holder{kept: empty()}, all: [Holder{kept: empty()}, Holder{kept: empty()}]}

def of_global() -> void can[Memory.Allocate, Abort.Panic]:
    can Global{Read, Write}:
        can Host with Numbers(&all_numbers):
            every(30)

def of_global_struct() -> void can[Memory.Allocate, Abort.Panic]:
    can Global{Read, Write}:
        can Host with Keeping(&all_kept):
            every(20)
        region beside(4096):
            can Host with KeepingRest(&all_kept):
                every(10)

def of_global_field() -> void can[Memory.Allocate, Abort.Panic]:
    can Global{Read, Write}:
        all_kept.numbers.truncate(0)
        can Host with Numbers(&all_kept.numbers):
            deeper(30)

def other_work() -> i64 can[Memory.Allocate]:
    other: darray[darray[i64]] = [[77 for _ in 0..<50] for _ in 0..<100]
    (sum + row.count.i64() for row in other with sum: i64 = 0)

def numbered(numbers: darray[i64]&) -> bool can[Memory.Allocate, Abort.Panic]:
    other_work() == 5000 and numbers.count == 30 and all number in 0..<30 where numbers[number] == number

def holds(kept: Kept&) -> bool can[Memory.Allocate, Abort.Panic]:
    numbered(&kept.numbers) and kept.rows.count == 30 and all number in 0..<30 where kept.rows[number].count == 2 and kept.rows[number][1] == number + 1

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        parameter: mutable Kept = empty()
        of_parameter(&parameter)
        return 1 if not holds(&parameter)
        field: mutable Holder = Holder{kept: empty()}
        of_field(&field)
        return 2 if not holds(&field.kept)
        array_field: mutable Kept = empty()
        of_array_field(&array_field)
        return 3 if not numbered(&array_field.numbers)
        nested: mutable Outer = outer_of()
        of_field_of_field(&nested)
        return 4 if not holds(&nested.holder.kept)
        elements: mutable darray[Kept] = [empty()]
        of_element(&elements)
        return 5 if not holds(&elements[0])
        every_element: mutable Outer = outer_of()
        of_every_element(&every_element)
        return 6 if not holds(&every_element.all[0].kept) or not holds(&every_element.all[1].kept)
        first: mutable Holder = Holder{kept: empty()}
        second: mutable Holder = Holder{kept: empty()}
        of_two_owners(&first, &second)
        return 7 if not holds(&first.kept) or not holds(&second.kept)
        beside_a_region: mutable Holder = Holder{kept: empty()}
        in_a_region(&beside_a_region)
        return 8 if not holds(&beside_a_region.kept)
        lambda_parameter: mutable Kept = empty()
        by_lambda(&lambda_parameter)
        return 9 if not holds(&lambda_parameter)
        lambda_field: mutable Holder = Holder{kept: empty()}
        by_lambda_field(&lambda_field)
        return 10 if not holds(&lambda_field.kept)
        lambda_first: mutable Holder = Holder{kept: empty()}
        lambda_second: mutable Kept = empty()
        by_lambda_two(&lambda_first, &lambda_second)
        return 11 if not holds(&lambda_first.kept) or not holds(&lambda_second)
        inner_lambda: mutable Kept = empty()
        by_inner_lambda(&inner_lambda)
        return 12 if not holds(&inner_lambda)
        can Global{Read, Write}:
            of_global()
            return 13 if not numbered(&all_numbers)
            of_global_struct()
            return 14 if not holds(&all_kept)
            of_global_field()
            15 if not holds(&all_kept) else 0
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/places" "$work/places.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "it does not build at $level"; }
  status=0; "$work/places" || status=$?
  [ "$status" -eq 0 ] || fail "form $status is wrong at $level"
done
echo "captured places smoke PASS"
