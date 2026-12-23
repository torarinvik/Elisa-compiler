#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A C thread type held by a program has the size and the alignment C gives it on the target, not
# on the machine that compiles. Where they are not known, each place that would hold one is
# refused and a reference is not.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/thread-type-layout.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "thread type layout smoke FAIL: $1" >&2; exit 1; }

cat >"$WORK/types.elisa" <<'TEXT'
@c_opaque(pthread.h, pthread_mutex_t)
extern Mutex
@c_opaque(pthread.h, pthread_cond_t)
extern Condition
@c_opaque(pthread.h, pthread_once_t)
extern Once
TEXT

cat "$WORK/types.elisa" - >"$WORK/held.elisa" <<'TEXT'
struct Guarded:
    flag: u8
    mutex: mutable Mutex
    condition: mutable Condition
    once: mutable Once

def flag_of(guarded: Guarded&) -> u8:
    guarded.flag
TEXT

cat "$WORK/types.elisa" - >"$WORK/lent.elisa" <<'TEXT'
extern pthread_mutex_lock(mutex: mutable Mutex&) -> i32 can[Sync.Lock]

struct Lent:
    mutex: mutable Mutex&

def lock(mutex: mutable Mutex&) -> i32 can[Sync.Lock]:
    pthread_mutex_lock(mutex)
TEXT

cat "$WORK/types.elisa" - >"$WORK/places.elisa" <<'TEXT'
struct Guarded:
    mutex: mutable Mutex
enum Lock:
    Free
    Held(mutex: Mutex)
def parameter(mutex: Mutex) -> void:
    pass
def local() -> void can[Unsafe.PointerCast]:
    if true:
        once: Once = zeroed can Unsafe.PointerCast
def list(conditions: darray[Condition]&) -> void:
    pass
TEXT

# Compiles held.elisa for TRIPLE and compares the fields after the flag with LAYOUT.
expect_layout() {
    local triple="$1" layout="$2"
    "$STAGE1" -emit llvm -target-triple "$triple" -o "$WORK/held.ll" "$WORK/held.elisa" >"$WORK/held.log" 2>&1 || {
        cat "$WORK/held.log" >&2
        fail "$triple was refused"
    }
    grep -Fq "%Guarded = type { i8, $layout }" "$WORK/held.ll" || {
        grep '%Guarded = ' "$WORK/held.ll" >&2 || true
        fail "$triple does not lay the thread types out as $layout"
    }
}

expect_layout arm64-apple-macosx14.0.0 '[8 x i64], [6 x i64], [2 x i64]'
expect_layout x86_64-apple-macosx14.0.0 '[8 x i64], [6 x i64], [2 x i64]'
expect_layout x86_64-unknown-linux-gnu '[5 x i64], [6 x i64], [1 x i32]'
expect_layout aarch64-unknown-linux-gnu '[6 x i64], [6 x i64], [1 x i32]'
expect_layout aarch64-unknown-linux-musl '[5 x i64], [6 x i64], [1 x i32]'
echo "  each known target has the layout of its own C library"

cat >"$WORK/places.expected" <<'TEXT'
8:20 pthread_mutex_t
11:17 pthread_mutex_t
12:22 pthread_mutex_t
16:15 pthread_once_t
17:29 pthread_cond_t
TEXT
for triple in x86_64-pc-windows-gnu x86_64-unknown-freebsd aarch64-linux-android21; do
    ! "$STAGE1" -emit check -target-triple "$triple" "$WORK/places.elisa" >"$WORK/places.log" 2>&1 || fail "$triple accepted a thread type of unknown size"
    sed -nE 's/.*places\.elisa:([0-9]+:[0-9]+)-[0-9]+: the size and alignment of ([a-z_]+) on this target are not known.*/\1 \2/p' "$WORK/places.log" | LC_ALL=C sort -n >"$WORK/places.found"
    diff "$WORK/places.expected" "$WORK/places.found" >&2 || fail "$triple does not refuse each place that holds a thread type"
    "$STAGE1" -emit llvm -target-triple "$triple" -o "$WORK/lent.ll" "$WORK/lent.elisa" >"$WORK/lent.log" 2>&1 || {
        cat "$WORK/lent.log" >&2
        fail "$triple refused a reference to a thread type"
    }
done
echo "  a target of unknown layout refuses a thread type held by a program and accepts a reference to one"
echo "thread type layout smoke OK"
