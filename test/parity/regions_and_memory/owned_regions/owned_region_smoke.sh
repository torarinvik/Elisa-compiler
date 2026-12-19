#!/usr/bin/env bash
# Regions that change owner, and the values that live in them.
#
# A region returned with `return move r` leaves its local empty, so the free that the frame
# still runs at its exit releases nothing that left with the move. Before, the frame freed the
# region it had just handed over, and the caller kept a region whose blocks were already
# released.
#
# After a bare `region NAME(size)`, the values the following statements build live in NAME,
# where the analyzer ties them: they were built in the function's own region instead, which
# a holder that takes NAME along with them would outlive.
#
# Usage: test/parity/regions_and_memory/owned_regions/owned_region_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/owned-region.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "owned region smoke FAIL: $1" >&2; exit 1; }

# Builds standard input at -O0 and -O2 and expects each program to exit with the given status.
runs() {
  local name="$1" expected="$2" level status
  cat > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; "$work/$name" || status=$?
    [ "$status" -eq "$expected" ] || fail "$name $level: exited $status, expected $expected"
  done
}

runs returned_region 7 <<'PROGRAM'
def make() -> Arena:
    region kept(4096)
    return move kept

def main() -> i64:
    memory: Arena = make()
    destroy memory
    7
PROGRAM
"$ELISAC" -O0 -emit llvm -o "$work/returned_region.ll" "$work/returned_region.elisa" > "$work/log" 2>&1 || fail "returned_region: no LLVM: $(head -1 "$work/log")"
# The frame's own free of `kept` must come after the local was read for the caller and emptied.
awk '/^define .*@make\(/ { inside = 1 } inside && /= load .*, ptr %kept/ { read = 1 }
     inside && read && /zeroinitializer, ptr %kept/ { emptied = 1 }
     inside && /call void @arena_free\(ptr %kept\)/ { freed = 1; ok = emptied }
     inside && /^}/ { exit !(freed && ok) }' "$work/returned_region.ll" ||
  fail "returned_region: make frees the region it returns without emptying its local"
# Expects standard input to be refused with a diagnostic that matches the given pattern.
refused() {
  local name="$1" pattern="$2"
  cat > "$work/$name.elisa"
  if "$ELISAC" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/log" 2>&1; then fail "$name: accepted"; fi
  grep -qE "$name.elisa:[0-9]+(:[0-9-]+)?: .*$pattern" "$work/log" || fail "$name: wrong diagnostic: $(grep -v warning "$work/log" | head -1)"
}

runs bare_region_values 3 <<'PROGRAM'
def main() -> i64:
    region memory(4096)
    items: mutable darray[i64] = [1]
    items.push(2)
    total: i64 = items[0] + items[1]
    destroy memory
    total
PROGRAM
"$ELISAC" -O0 -emit llvm -o "$work/bare_region_values.ll" "$work/bare_region_values.elisa" > "$work/log" 2>&1 || fail "bare_region_values: no LLVM: $(head -1 "$work/log")"
grep -q "@arena_alloc(ptr %memory," "$work/bare_region_values.ll" || fail "bare_region_values: the literal is not built in region memory"
grep -q "@__elisa_darray_grow(ptr %items, .*ptr %memory)" "$work/bare_region_values.ll" || fail "bare_region_values: items does not grow in region memory"
refused bare_region_value_after_destroy 'invalidated by destroy of region "memory"' <<'PROGRAM'
def main() -> i64:
    region memory(4096)
    items: mutable darray[i64] = [1]
    destroy memory
    items[0]
PROGRAM
# A struct with an `owned region` field holds that region: it frees it when it dies, or at
# `destroy holder`, and what is read out of the region borrows from the holder.
runs holder_destroyed 10 <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def grow(holder: mutable Holder&) -> void:
    holder.values.push(4)

def main() -> i64:
    holder: mutable Holder = open()
    grow(&holder)
    total: i64 = holder.values[0] + holder.values[1] + holder.values[2] + holder.values[3]
    destroy holder
    total
PROGRAM
"$ELISAC" -O0 -emit llvm -o "$work/holder_destroyed.ll" "$work/holder_destroyed.elisa" > "$work/log" 2>&1 || fail "holder_destroyed: no LLVM: $(head -1 "$work/log")"
# What grows a holder's field allocates in the holder's own region, not the caller's frame.
awk '/^define .*@grow\(/ { inside = 1 } inside && /@__elisa_darray_grow\(.*ptr %holder.region.place\)/ { found = 1 }
     inside && /^}/ { exit !found }' "$work/holder_destroyed.ll" || fail "holder_destroyed: grow does not grow values in the holder's region"
runs holder_dropped 9 <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def main() -> i64:
    holder: mutable Holder = open()
    other: mutable Holder = move holder
    other.values.push(9)
    other.values[3]
PROGRAM
"$ELISAC" -O0 -emit llvm -o "$work/holder_dropped.ll" "$work/holder_dropped.elisa" > "$work/log" 2>&1 || fail "holder_dropped: no LLVM: $(head -1 "$work/log")"
# The moved-from holder is disarmed; the one that dies frees its region once.
frees="$(awk '/^define .*@main\(/ { inside = 1 } inside && /call void @arena_free\(ptr %holder.region.slot/ { count++ } inside && /^}/ { print count + 0; exit }' "$work/holder_dropped.ll")"
[ "$frees" -eq 2 ] || fail "holder_dropped: expected a guarded free per holder, found $frees"
refused holder_region_copied 'region "memory" is move-only: write `move memory`' <<'PROGRAM'
struct Counter:
    memory: owned region
    total: i64

def main() -> i64:
    region memory(4096)
    counter: Counter = Counter{memory: memory, total: 1}
    counter.total
PROGRAM
refused holder_copied 'linear value "holder" must be moved explicitly' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def main() -> i64:
    holder: Holder = open()
    copy: Holder = holder
    copy.values[0]
PROGRAM
refused holder_used_after_destroy 'linear value "holder" cannot be used: usage facts were consumed by destroy of "holder"' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def main() -> i64:
    holder: mutable Holder = open()
    destroy holder
    holder.values[0]
PROGRAM
refused holder_value_after_destroy 'value "kept" cannot be used: region dependency facts were invalidated by destroy of "holder"' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def main() -> i64:
    holder: mutable Holder = open()
    kept: darray[i64] = holder.values
    destroy holder
    kept[0]
PROGRAM
refused holder_call_result_after_destroy 'value "keeper" cannot be used: region dependency facts were invalidated by destroy of "holder"' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

struct Keeper:
    values: darray[i64]

def keep(holder: Holder&) -> Keeper:
    Keeper{values: holder.values}

def main() -> i64:
    holder: mutable Holder = open()
    keeper: Keeper = keep(&holder)
    destroy holder
    keeper.values[0]
PROGRAM
refused holder_value_returned 'cannot return value: region dependency facts include local region "holder"' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def leak() -> darray[i64]:
    holder: mutable Holder = open()
    holder.values

def main() -> i64:
    values: darray[i64] = leak()
    values[0]
PROGRAM
echo "owned region smoke OK: a returned region is emptied before its frame frees it; values built after a bare region live in it; a holder frees its region once and nothing borrowed from it outlives it"
