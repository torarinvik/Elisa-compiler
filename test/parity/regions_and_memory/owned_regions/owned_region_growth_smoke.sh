#!/usr/bin/env bash
# Containers that live in a region some value owns, changed by the functions that value is
# passed to. What they allocate must stay valid for as long as the owner does.
#
# Freed memory often keeps its bytes, so every program runs with the allocator told to
# overwrite what is freed (MallocScribble on macOS, MALLOC_PERTURB_ with glibc).
#
# Usage: test/parity/regions_and_memory/owned_regions/owned_region_growth_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/owned-region-growth.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "owned region growth smoke FAIL: $1" >&2; exit 1; }

# Builds standard input at -O0 and -O2 and expects each program to exit with status 0.
runs() {
  local name="$1" level status
  cat > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 "$work/$name" || status=$?
    [ "$status" -eq 0 ] || fail "$name $level: exited $status, expected 0"
  done
}

# A call to a function with an error union grows each container in the region of its own owner:
# through `try`, `try ... else` and `catch`, with two owners, with labelled arguments, with an
# owner passed by value, and when the callee fails after it grew the container.
runs fallible_growth <<'PROGRAM'
error Bad:
    Worse

struct Holder:
    memory: owned region
    numbers: mutable darray[i64] @memory

def opened() -> Holder:
    region memory(4096)
    Holder{memory: move memory, numbers: []}

def grow(values: mutable darray[i64]&, count: i64) -> void error[Bad] can[Memory.Allocate, Abort.Panic]:
    for index in 0..<count |values|:
        values.push(index)
    raise Bad.Worse if count == 7

def counted(values: mutable darray[i64]&, count: i64) -> i64 error[Bad] can[Memory.Allocate, Abort.Panic]:
    try grow(values, count)
    values.count.i64()

def by_try(holder: mutable Holder&) -> void error[Bad] can[Memory.Allocate, Abort.Panic]:
    scratch: mutable darray[i64] = [index for index in 0..<50]
    try grow(&holder.numbers, 100)
    try grow(&scratch, 100)

def by_else(holder: mutable Holder&) -> i64 can[Memory.Allocate, Abort.Panic]:
    scratch: mutable darray[i64] = [index for index in 0..<50]
    (try counted(&holder.numbers, 100) else 0) + (try counted(&scratch, 7) else 0)

def by_catch(holder: mutable Holder&, count: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
    catch counted(&holder.numbers, count):
        found: found
        error reason: 0 - 1

def both(first: mutable darray[i64]&, second: mutable darray[i64]&, count: i64) -> void error[Bad] can[Memory.Allocate, Abort.Panic]:
    for index in 0..<count |first, second|:
        first.push(index)
        second.push(index)

def crossed(holder: mutable Holder&, other: mutable Holder&) -> void error[Bad] can[Memory.Allocate, Abort.Panic]:
    try both(&holder.numbers, &other.numbers, 100)

def labelled(holder: mutable Holder&, other: mutable Holder&) -> void error[Bad] can[Memory.Allocate, Abort.Panic]:
    try both(second: &holder.numbers, first: &other.numbers, count: 100)

def scribble() -> bool can[Memory.Allocate, Abort.Panic]:
    scratch: darray[i64] = [-7 for _ in 0..<30000]
    all value in scratch where value == -7

def whole(holder: Holder&) -> bool can[Abort.Panic]:
    holder.numbers.count >= 100 and (all index in 0..<100 where holder.numbers[index] == index.i64())

# The owner travels by value: what grows in it must still be there when it comes back.
def filled(holder: mutable Holder) -> Holder error[Bad] can[Memory.Allocate, Abort.Panic]:
    try grow(&holder.numbers, 100)
    move holder

def kept_after_call() -> Holder error[Bad] can[Memory.Allocate, Abort.Panic]:
    try filled(opened())

def refused(holder: mutable Holder) -> Holder error[Bad] can[Memory.Allocate, Abort.Panic]:
    try grow(&holder.numbers, 7)
    move holder

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    a: mutable Holder = opened()
    b: mutable Holder = opened()
    c: mutable Holder = opened()
    first: i32 = catch by_try(&a):
        _: 0
        error reason: 1
    second: i64 = by_else(&b)
    third: i64 = by_catch(&c, 100)
    fourth: i64 = by_catch(&c, 7)
    d: mutable Holder = opened()
    e: mutable Holder = opened()
    fifth: i32 = catch crossed(&d, &e):
        _: 0
        error reason: 1
    destroy d
    f: mutable Holder = opened()
    g: mutable Holder = opened()
    sixth: i32 = catch labelled(&f, &g):
        _: 0
        error reason: 1
    destroy f
    seventh: i32 = catch refused(opened()):
        kept: 1
        error reason: 0
    empty: Holder = opened()
    h: Holder = try kept_after_call() else move empty
    clean: bool = scribble()
    return 1 if first != 0 or not whole(&a)
    return 2 if second != 100 or not whole(&b)
    return 3 if third != 100 or fourth != -1 or not whole(&c)
    return 4 if fifth != 0 or not whole(&e)
    return 5 if sixth != 0 or not whole(&g)
    return 6 if seventh != 0
    return 7 if not whole(&h)
    0 if clean else 8
PROGRAM

echo "owned region growth smoke OK"
