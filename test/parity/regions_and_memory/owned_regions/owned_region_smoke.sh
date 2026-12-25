#!/usr/bin/env bash
# Regions that change owner, and the values that live in them.
#
# A region that is moved into the holder a function returns leaves its local empty, so the free that the frame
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
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def make() -> Holder:
    region kept(4096)
    values: darray[i64] @kept = [3, 4]
    Holder{memory: move kept, values: move values}

def main() -> i64:
    holder: Holder = make()
    total: i64 = holder.values[0] + holder.values[1]
    destroy holder
    total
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
awk '/^define .*@grow\(/ { inside = 1 } inside && /@__elisa_darray_grow\(.*ptr %holder.region.place[0-9]*\)/ { found = 1 }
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
# Through a mutable reference, `destroy` frees the holder's regions and resets them and what
# lives in them; the holder stays usable and its other fields keep their values.
runs holder_reset_through_reference 131 <<'PROGRAM'
struct Learner:
    seen: mutable darray[i64]
    total: mutable i64

struct Capsule:
    memory: owned region
    learner: mutable Learner @memory
    closed: mutable bool

def open() -> Capsule:
    region memory(4096)
    Capsule{memory: move memory, learner: Learner{seen: [1, 2], total: 3}, closed: false}

def step(owner: mutable Capsule&?, value: i64) -> i64:
    if owner is live:
        live.learner.seen.push(value)
        return live.learner.seen.count.i64()
    0

def close(owner: mutable Capsule&) -> void:
    destroy owner
    owner.closed <- true

def main() -> i64:
    holder: mutable Capsule = open()
    count: i64 = step(&holder, 5)
    close(&holder)
    holder.learner.seen.push(7)
    count * 10 + holder.learner.seen.count.i64() + (100 if holder.closed else 0)
PROGRAM
"$ELISAC" -O0 -emit llvm -o "$work/holder_reset_through_reference.ll" "$work/holder_reset_through_reference.elisa" > "$work/log" 2>&1 || fail "holder_reset_through_reference: no LLVM: $(head -1 "$work/log")"
awk '/^define .*@step\(/ { inside = 1 } inside && /@__elisa_darray_grow\(.*ptr %holder.region.place[0-9]*\)/ { found = 1 }
     inside && /^}/ { inside = 0 } END { exit found ? 0 : 1 }' "$work/holder_reset_through_reference.ll" ||
  fail "holder_reset_through_reference: a holder bound by \`is\` does not grow in its own region"
awk '/^define .*@def\.close\(/ { inside = 1 } inside && /@arena_free\(ptr %holder.reset.field/ { freed = 1 }
     inside && freed && /store .* zeroinitializer, ptr %holder.reset.field/ { emptied = 1 }
     inside && /^}/ { inside = 0 } END { exit freed && emptied ? 0 : 1 }' "$work/holder_reset_through_reference.ll" ||
  fail "holder_reset_through_reference: close does not free and empty the region"
refused holder_reset_through_readonly_reference 'must be a mutable reference' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def close(holder: Holder&) -> void:
    destroy holder

def main() -> i64:
    holder: mutable Holder = open()
    close(&holder)
    0
PROGRAM
refused holder_value_after_reset 'value "kept" cannot be used: region dependency facts were invalidated by destroy of "holder"' <<'PROGRAM'
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}

def close(holder: mutable Holder&) -> i64:
    kept: darray[i64] = holder.values
    destroy holder
    kept[0]

def main() -> i64:
    holder: mutable Holder = open()
    close(&holder)
PROGRAM
# A holder literal that takes a region along owns what lives there, so it may be stored through a
# reference that outlives the frame the region was opened in; a value from another region may not.
runs holder_stored_through_reference 5 <<'PROGRAM'
error Failure:
    Bad

struct Learner:
    seen: mutable darray[i64]

struct Capsule:
    memory: owned region
    learner: mutable Learner @memory
    closed: mutable bool

def new_learner(count: i64) -> Learner error[Failure]:
    raise Failure.Bad if count < 0
    Learner{seen: [value for value in 0..<count]}

def open(owner: mutable Capsule&, count: i64) -> void error[Failure]:
    region memory(4096)
    owner <- Capsule{memory: move memory, learner: try new_learner(count), closed: false}

def run() -> i64 error[Failure]:
    region memory(64)
    holder: mutable Capsule = Capsule{memory: move memory, learner: Learner{seen: []}, closed: false}
    try open(&holder, 5)
    holder.learner.seen.count.i64()

def main() -> i64:
    try run() else 1
PROGRAM
refused holder_stored_with_other_region 'value in region "other" is stored into "owner", which outlives the region' <<'PROGRAM'
struct Learner:
    seen: mutable darray[i64]

struct Capsule:
    memory: owned region
    learner: mutable Learner @memory
    closed: mutable bool

def open(owner: mutable Capsule&) -> void:
    region memory(4096)
    region other(4096):
        values: darray[i64] @other = [1, 2, 3]
        owner <- Capsule{memory: move memory, learner: Learner{seen: values}, closed: false}

def main() -> i64:
    region memory(64)
    holder: mutable Capsule = Capsule{memory: move memory, learner: Learner{seen: []}, closed: false}
    open(&holder)
    holder.learner.seen.count.i64()
PROGRAM
runs holder_built_from_earlier_settings 5 <<'PROGRAM'
struct Settings:
    count: i64

struct Learner:
    settings: Settings
    seen: mutable darray[i64]

struct Capsule:
    memory: owned region
    learner: mutable Learner @memory
    closed: mutable bool

def new_learner(settings: Settings) -> Learner:
    Learner{settings: settings, seen: [value for value in 0..<settings.count]}

def open(owner: mutable Capsule&, count: i64) -> void:
    settings: Settings = Settings{count: count}
    region memory(4096)
    owner <- Capsule{memory: move memory, learner: new_learner(settings), closed: false}

def main() -> i64:
    region memory(64)
    holder: mutable Capsule = Capsule{memory: move memory, learner: Learner{settings: Settings{count: 0}, seen: []}, closed: false}
    open(&holder, 5)
    holder.learner.seen.count.i64()
PROGRAM
"$ELISAC" -O0 -emit llvm -o "$work/earlier_settings.ll" "$work/holder_built_from_earlier_settings.elisa" > "$work/log" 2>&1 || fail "holder_built_from_earlier_settings: no LLVM: $(head -1 "$work/log")"
# `settings` holds no region storage, so it cannot pull the learner into the frame's own region.
awk '/^define .*@def\.open\(/ { inside = 1 } inside && /call .*@new_learner\(.*ptr %memory\)/ { found = 1 }
     inside && /^}/ { inside = 0 } END { exit found ? 0 : 1 }' "$work/earlier_settings.ll" ||
  fail "holder_built_from_earlier_settings: the learner is not built in the holder's region"
echo "owned region smoke OK: a returned region is emptied before its frame frees it; values built after a bare region live in it, whatever region-free values they read; a holder frees its region once, resets through a reference, and nothing borrowed from it outlives it"
