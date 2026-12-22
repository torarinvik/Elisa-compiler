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
