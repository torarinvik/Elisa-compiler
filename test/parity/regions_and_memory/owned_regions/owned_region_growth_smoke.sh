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

# Expects standard input to be refused with a message that contains the given text.
refused() {
  local name="$1" expected="$2"
  cat > "$work/$name.elisa"
  if "$ELISAC" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/log" 2>&1; then fail "$name: accepted"; fi
  grep -qF "$expected" "$work/log" || fail "$name: wrong message: $(grep -v warning "$work/log" | head -1)"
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

# A callee builds its result in the region of the first container it grows. When that region
# ends with the calling function, the result would be freed with it, so the call is refused.
refused result_of_local_owner 'returns storage that would live in the owner it grows' <<'PROGRAM'
error Bad:
    Worse

struct Holder:
    memory: owned region
    numbers: mutable darray[i64] @memory

def opened() -> Holder:
    region memory(4096)
    Holder{memory: move memory, numbers: []}

def listed(values: mutable darray[i64]&, count: i64) -> darray[i64] error[Bad] can[Memory.Allocate, Abort.Panic]:
    raise Bad.Worse if count < 0
    values.push(count)
    [index for index in 0..<count]

def result() -> darray[i64] error[Bad] can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    try listed(&holder.numbers, 100)
PROGRAM

# What a function leaves in the fields of a value that owns a region is built in that region,
# not in the memory of the call: a local, a call's result, a field, elements added in a loop
# and a literal's parts.
runs stored_in_holder <<'PROGRAM'
extern calloc(count: usize, size: usize) -> uintptr

struct Row:
    items: mutable darray[i64]

struct Holder:
    memory: owned region
    row: mutable Row @memory
    rows: mutable darray[Row] @memory

def opened() -> Holder:
    region memory(4096)
    Holder{memory: move memory, row: Row{items: []}, rows: []}

def made(count: i64) -> Row can[Memory.Allocate, Abort.Panic]:
    Row{items: [index for index in 0..<count]}

def named(holder: mutable Holder&) -> i64 can[Memory.Allocate, Abort.Panic]:
    fresh: Row = made(100)
    holder.row <- fresh
    holder.row.items.count.i64()

def called(holder: mutable Holder&) -> i64 can[Memory.Allocate, Abort.Panic]:
    holder.row <- made(100)
    holder.row.items.count.i64()

def field(holder: mutable Holder&) -> i64 can[Memory.Allocate, Abort.Panic]:
    items: darray[i64] = [index for index in 0..<100]
    if items.count > 3:
        holder.row.items <- items
    holder.row.items.count.i64()

def pushed(holder: mutable Holder&) -> i64 can[Memory.Allocate, Abort.Panic]:
    for _ in 0..<3 |holder|:
        fresh: Row = made(100)
        holder.rows.push(fresh)
    holder.row <- holder.rows[2]
    holder.rows.count.i64()

def literal(holder: mutable Holder&) -> i64 can[Memory.Allocate, Abort.Panic]:
    items: darray[i64] = [index for index in 0..<100]
    holder.rows.push(Row{items: items})
    holder.row <- holder.rows[0]
    holder.rows.count.i64()

def spot(handle: uintptr) -> mutable Holder& can[Unsafe.PointerCast]:
    handle.cast[mutable Holder&] can Unsafe.PointerCast

def placed(holder: Holder) -> uintptr can[Unsafe.PointerCast]:
    address: uintptr = calloc(1, size_of(Holder))
    place: mutable Holder& = address.cast[mutable Holder&] can Unsafe.PointerCast
    place[0] <- move holder
    address

def scribble() -> bool can[Memory.Allocate, Abort.Panic]:
    scratch: darray[i64] = [-7 for _ in 0..<30000]
    all value in scratch where value == -7

def whole(handle: uintptr) -> bool can[Abort.Panic, Unsafe.PointerCast]:
    holder: Holder& = spot(handle)
    holder.row.items.count == 100 and (all index in 0..<100 where holder.row.items[index] == index.i64())

# Each call allocates in memory of its own that is freed when it returns, as a call from Python or C does.
def changed(handle: uintptr, way: i64) -> i64 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    holder: mutable Holder& = spot(handle)
    if way == 0:
        return named(holder)
    if way == 1:
        return called(holder)
    if way == 2:
        return field(holder)
    if way == 3:
        return pushed(holder)
    literal(holder)

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    for way in 0..<5:
        handle: uintptr = placed(opened())
        _ = changed(handle, way)
        return 9 if not scribble()
        return (way + 1).i32() if not whole(handle)
    0
PROGRAM

# Two owners have no region in common, so a body that leaves storage in both is refused.
refused stored_in_two_holders 'may alias storage in different caller regions' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def both(first: mutable Holder&, second: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    left: darray[i64] = [index for index in 0..<100]
    right: darray[i64] = [index for index in 0..<100]
    first.values <- left
    second.values <- right
PROGRAM

# A C export gives its target a region for each container the target grows. The region ends
# with the call, so only a value that owns the region it grows in may be changed that way.
runs exported_growth <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def opened() -> Holder:
    region memory(4096)
    Holder{memory: move memory, values: []}

module Growth:
    public:
        def both(first: mutable Holder&, second: mutable Holder&, count: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
            for index in 0..<count |first, second|:
                first.values.push(index)
                second.values.push(index)
            first.values.count.i64()

export fn grow_both(first: mutable Holder&, second: mutable Holder&, count: i64) -> i64 = Growth::both

def scribble() -> bool can[Memory.Allocate, Abort.Panic]:
    scratch: darray[i64] = [-7 for _ in 0..<30000]
    all value in scratch where value == -7

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    first: mutable Holder = opened()
    second: mutable Holder = opened()
    count: i64 = grow_both(&first, &second, 1000)
    return 1 if count != 1000 or not scribble()
    0 if (all index in 0..<1000 where first.values[index] == index.i64() and second.values[index] == index.i64()) else 2
PROGRAM
refused exported_caller_growth 'it grows a container of its caller, which has no region to grow in' <<'PROGRAM'
struct Holder:
    values: mutable darray[i64]

module Growth:
    public:
        def one(holder: mutable Holder&, value: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
            holder.values.push(value)
            holder.values.count.i64()

export fn grow_one(holder: mutable Holder&, value: i64) -> i64 = Growth::one
PROGRAM

echo "owned region growth smoke OK"
