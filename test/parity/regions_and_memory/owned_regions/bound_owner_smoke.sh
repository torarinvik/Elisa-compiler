#!/usr/bin/env bash
# What an owner of a region grows lives in its region, however the local that is the owner got
# its value: from a call, from `try`, from the recovery of `try` or `get`, in an arm of `catch`
# or `match`, out of a tuple, or as what a loop gives. Grown in the region of the function, it
# would be lost once the owner is kept where no region is given, as behind an address.
#
# Usage: test/parity/regions_and_memory/owned_regions/bound_owner_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/bound-owner.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "bound owner smoke FAIL: $1" >&2; exit 1; }

check() {  # NAME, the body of `restored` on standard input
  { cat <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

@link_name("calloc")
extern take_room(count: usize, size: usize) -> uintptr

error Bad:
    Setting

struct Owner:
    memory: owned region
    shares: mutable darray[i64] @memory

struct Room[Value]:
    value: mutable Value

def begin(rule: i64) -> Owner error[Bad] can[Memory.Allocate]:
    raise Bad.Setting if rule < 0
    region memory(4096)
    shares: mutable darray[i64] @memory = []
    Owner{memory: move memory, shares: move shares}

def plain(rule: i64) -> Owner can[Memory.Allocate]:
    region memory(4096)
    shares: mutable darray[i64] @memory = [rule]
    _ = shares.pop()
    Owner{memory: move memory, shares: move shares}

def maybe(rule: i64) -> Owner? can[Memory.Allocate]:
    return null if rule < 0
    plain(rule)

def both(rule: i64) -> (owner: Owner, count: i64) can[Memory.Allocate]:
    (plain(rule), 3)

def restored(rule: i64) -> Owner error[Bad] can[Memory.Allocate, Abort.Panic]:
PROGRAM
    cat
    cat <<'PROGRAM'

def room_at[Value](address: u64) -> mutable Room[Value]& can[Unsafe.PointerCast]:
    address.uintptr().cast[mutable Room[Value]&]

def fill[Value](room: mutable Room[Value]&, value: Value) -> void:
    room[0] <- Room[Value]{value: move value}

def at[Value](address: u64) -> mutable Value& can[Unsafe.PointerCast]:
    &room_at[Value](address).value

def kept(rule: i64) -> u64 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    catch restored(rule):
        found:
            address: u64 = take_room(1, size_of(Room[Owner])).u64()
            fill[Owner](room_at[Owner](address), move found)
            address
        error _: 0

def noise(count: i64) -> i64 can[Memory.Allocate]:
    other: darray[i64] = [77 for _ in 0..<count]
    (sum + value for value in other with sum: i64 = 0)

def main() -> i64:
    can Memory.Allocate, Abort.Panic, Unsafe.PointerCast:
        address: u64 = kept(1)
        return 9 if address == 0
        return 8 if noise(3000) != 231000 or noise(50) != 3850
        owner: mutable Owner& = at[Owner](address)
        return 1 if owner.shares.count != 50
        0 if all n in 0..<50 where owner.shares[n.usize()] == n else 2
PROGRAM
  } > "$work/program.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/program" "$work/program.elisa" > "$work/log" 2>&1 ||
      { grep -v warning "$work/log" >&2; fail "$1 is refused at $level"; }
    status=0; MallocScribble=1 MALLOC_PERTURB_=165 "$work/program" || status=$?
    [ "$status" -eq 0 ] || fail "$1: value $status is wrong at $level"
  done
}

grown() {  # NAME LINES: LINES declare the owner `a`, which then grows
  { printf '%s\n' "$2"; printf '    for n in 0..<50 |a|:\n        a.shares.push(n)\n    move a\n'; } | check "$1"
}
grown "a call" '    a: mutable Owner = plain(rule)'
grown "try" '    a: mutable Owner = try begin(rule)'
grown "try without a type" '    a = try begin(rule)'
grown "try with a recovery" '    a: mutable Owner = try begin(rule) else raise Bad.Setting'
grown "get with a recovery" '    a: mutable Owner = get maybe(rule) else raise Bad.Setting'
grown "a value of match" $'    a: mutable Owner = match rule:\n        1: plain(1)\n        _: plain(2)'
grown "a part of a tuple" $'    a, count = both(rule)\n    raise Bad.Setting if count != 3'
check "an arm of catch" <<'PROGRAM'
    catch begin(rule):
        a:
            for n in 0..<50 |a|:
                a.shares.push(n)
            move a
        error _: raise Bad.Setting
PROGRAM
check "an arm of match" <<'PROGRAM'
    match maybe(rule):
        null: raise Bad.Setting
        a:
            for n in 0..<50 |a|:
                a.shares.push(n)
            move a
PROGRAM
check "what a loop gives" <<'PROGRAM'
    for n in 0..<50 |a: Owner = try begin(rule)| -> move a:
        a.shares.push(n)
PROGRAM
check "the grown array stored again" <<'PROGRAM'
    a: mutable Owner = try begin(rule)
    for n in 0..<50 |a|:
        a.shares <- a.shares.push(n)
    move a
PROGRAM
check "several added at once" <<'PROGRAM'
    a: mutable Owner = try begin(rule)
    a.shares.extend([n for n in 0..<50])
    move a
PROGRAM
echo "bound owner smoke PASS"
