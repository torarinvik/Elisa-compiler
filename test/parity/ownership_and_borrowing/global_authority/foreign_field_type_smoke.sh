#!/usr/bin/env bash
# A container field keeps its type outside the module that declares its struct:
# storing a number there leaves the struct local, storing a global's alias does not.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
report() {
    out="$("$RPT")"
    grep -Fxq 'P 0' <<< "$out" || { printf 'did not parse:\n%s\n' "$out" >&2; exit 1; }
}
for container in 'view[f64]' 'view[view[f64]]' 'view[f64[4]]'; do
    index=''
    [[ "$container" == 'view[f64]' ]] || index='[0]'
    report <<ELISA
struct Record:
    losses: mutable $container
    checks: mutable $container
module Fitting:
    private:
        def noted(record: Record, place: usize) -> usize can[Abort.Panic]:
            record.losses[place]$index <-
                other = place + 1
                other.f64()
            record.checks.len
ELISA
    ! grep -Fq 'can[Global]' <<< "$out" || { printf '%s taken for a global:\n%s\n' "$container" "$out" >&2; exit 1; }
done
# So does an array, however its length is written.
for length in 4 'Part::Count' 'Part::Count + 1'; do
    for element in usize Cell; do
        value=''
        [[ "$element" == usize ]] || value='.value'
        report <<ELISA
global mutable total: i32 = 0
const module Part:
    Count: usize = 4
struct Cell:
    value: usize
struct Placed:
    starts: $element[$length]
module Layout:
    public:
        def first(items: darray[Placed]) -> darray[Placed]:
            items
module Network:
    public:
        def width(items: darray[Placed], number: usize) -> usize can[Abort.Panic]:
            starts = Layout::first(items)[0].starts
            starts[number]$value
ELISA
        ! grep -Fq 'can[Global]' <<< "$out" || { printf '%s[%s] taken for a global:\n%s\n' "$element" "$length" "$out" >&2; exit 1; }
    done
done
# A container's own size is a number, also where a call made the container. A field that a
# struct calls `len` is what its declaration says.
for container in 'view[u64]' 'mutable view[u64]' 'darray[u64]' sview; do
    for size in len count; do
        report <<ELISA
module Slices:
    public:
        def kept(values: $container) -> $container:
            values
        def shortened(values: $container) -> $container can[Abort.Panic]:
            length = kept(values).$size
            values[0:length]
ELISA
        ! grep -Fq 'can[Global]' <<< "$out" || { printf '%s.%s taken for a global:\n%s\n' "$container" "$size" "$out" >&2; exit 1; }
    done
done
# So is an element of a container of numbers that a call made, or that a parameter holds after
# an earlier write to it.
report <<'ELISA'
module Cells:
    def part(cells: mutable view[f64], first: usize) -> mutable view[f64] can[Abort.Panic]:
        cells[first:first + 2]
    public:
        def ratio(cells: mutable view[f64], place: usize) -> f64 can[Abort.Panic]:
            count = part(cells, 0)[place]
            0.0 if count == 0.0 else part(cells, 2)[place] / count
        def twice(cells: mutable view[f64], rate: f64) -> void:
            requires cells.len == 2
            cells[0] <-
                first = rate * cells[0]
                cells[0] + first
            cells[1] <-
                scale = cells[1]
                change = rate * (1.0 - scale)
                scale + change
ELISA
! grep -Fq 'can[Global]' <<< "$out" || { printf 'an element taken for a global:\n%s\n' "$out" >&2; exit 1; }
report <<'ELISA'
struct Places:
    starts: usize[3]
module Lookup:
    def places() -> Places:
        Places{starts: [1, 2, 3]}
    public:
        def second(number: u64) -> u64 can[Abort.Panic]:
            starts = places().starts
            starts[number.usize()].u64()
ELISA
! grep -Fq 'can[Global]' <<< "$out" || { printf 'an array member taken for a global:\n%s\n' "$out" >&2; exit 1; }
# So is a view that either branch of an `if` takes, whatever made it.
report <<'ELISA'
struct Pair:
    first: mutable view[f64]
    second: mutable view[f64]
module Shape:
    def halves(values: mutable view[f64]) -> Pair can[Abort.Panic]:
        Pair{first: values[0:values.len / 2], second: values[values.len / 2:]}
    public:
        def member(values: mutable view[f64], empty: bool) -> usize can[Abort.Panic]:
            upper = values if empty else halves(values).first
            upper.len
ELISA
! grep -Fq 'can[Global]' <<< "$out" || { printf 'a view from a branch taken for a global:\n%s\n' "$out" >&2; exit 1; }
# So is a part of a view that a call hands back.
report <<'ELISA'
struct Record:
    rates: view[f32]
module Layout:
    public:
        def rates(values: mutable view[f32]) -> mutable view[f32]:
            values
module Recording:
    public:
        def recorded(values: mutable view[f32], size: usize) -> Record can[Abort.Panic]:
            answers =
                last = size + 1
                Layout::rates(values)[size:last]
            Record{rates: answers}
ELISA
! grep -Fq 'can[Global]' <<< "$out" || { printf 'a part of a view taken for a global:\n%s\n' "$out" >&2; exit 1; }
# An element that holds a reference may still lead to a global.
report <<'ELISA'
struct Holder:
    total: mutable i32&
global mutable total: i32 = 0
module Cells:
    def part(cells: mutable view[Holder], first: usize) -> mutable view[Holder] can[Abort.Panic]:
        cells[first:first + 2]
    public:
        def taken(cells: mutable view[Holder]) -> i32:
            cells[0] <- Holder{total: &total} can Global{Read,Write}
            first = cells[0]
            first.total
        def passed(cells: mutable view[Holder]) -> i32:
            first = part(cells, 0)[0]
            first.total
        def chosen(cells: mutable view[Holder], early: bool) -> i32:
            first = cells[0] if early else part(cells, 0)[0]
            first.total
ELISA
for line in 11 14 17; do
    grep -Eq "L$line mutable global read requires can\[Global\]" <<< "$out" || { printf 'an element hides a global on line %s:\n%s\n' "$line" "$out" >&2; exit 1; }
done
report <<'ELISA'
struct Holder:
    len: mutable i32&
global mutable total: i32 = 0
module Holders:
    public:
        def made() -> Holder can[Global.Read]:
            Holder{len: &total}
        def taken() -> i32:
            made().len
        def chosen(early: bool) -> i32:
            holder = made() if early else made() can Global.Read
            holder.len
ELISA
for line in 9 12; do
    grep -Eq "L$line mutable global read requires can\[Global\]" <<< "$out" || { printf 'a field called len hides a global on line %s:\n%s\n' "$line" "$out" >&2; exit 1; }
done
# The address of a global stays one when a branch or a block yields it.
report <<'ELISA'
struct Pair:
    right: i64
global mutable total: i64 = 1
global mutable pair: Pair = Pair{right: 2}
def chosen(early: bool, other: i64&) -> i64:
    place = (&total can Global.Read) if early else other
    place[0]
def member(early: bool, other: i64&) -> i64:
    place = (&pair.right can Global.Read) if early else other
    place[0]
def yielded() -> i64:
    place =
        count = 3
        &pair.right can Global.Read
    place[0]
ELISA
for line in 7 10 15; do
    grep -Eq "L$line mutable global read requires can\[Global\]" <<< "$out" || { printf 'an address hides a global on line %s:\n%s\n' "$line" "$out" >&2; exit 1; }
done
# `Item` names different structs in the two scopes, and only the declaring one holds a reference.
report <<'ELISA'
struct Item:
    target: mutable i32&
struct Record:
    items: mutable darray[Item]
global mutable total: i32 = 0
module Fitting:
    private:
        struct Item:
            target: i32
        def kept(record: mutable Record, place: usize) -> i32 can[Abort.Panic]:
            record.items[place].target <-
                other = place + 1
                &total
            record.items[0].target
ELISA
grep -Fq 'can[Global]' <<< "$out" || { printf 'a stored global alias went unnoticed:\n%s\n' "$out" >&2; exit 1; }
echo 'foreign field type smoke OK'
