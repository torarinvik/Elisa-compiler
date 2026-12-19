#!/usr/bin/env bash
# What the standard library keeps to itself: the Arena type and `in OWNER:` over a region.
#
# User code places memory with regions, so both are refused in it. The compilers' own sources
# and the tests of the mechanisms set ELISACORE_STD_INTERNALS=1, which lifts the refusal.
#
# Usage: test/parity/regions_and_memory/owned_regions/std_internals_refused_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/std-internals.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "std internals refused smoke FAIL: $1" >&2; exit 1; }
unset ELISACORE_STD_INTERNALS

# Reads a program from standard input and expects the compiler to refuse it with the message.
refused() {
  local name="$1" message="$2"
  cat > "$work/$name.elisa"
  if "$ELISAC" -O0 -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1; then
    fail "$name: accepted"
  fi
  grep -qF "$message" "$work/log" || fail "$name: wrong diagnostic: $(grep -v warning "$work/log" | head -1)"
}

cat > "$work/arena.elisa" <<'PROGRAM'
def fill[@r](arena: mutable Arena& @r, count: i64) -> darray[i64] @r:
    values: mutable darray[i64] @r = []
    for value in 0..<count |values|:
        values.push(value)
    values

def main() -> i64:
    region scratch(4096):
        values: darray[i64] @scratch = fill(scratch, 7)
        return values.count.i64()
    0
PROGRAM
refused arena_type '`Arena` is internal to the standard library' < "$work/arena.elisa"
ELISACORE_STD_INTERNALS=1 "$ELISAC" -O0 -emit exe -o "$work/arena_allowed" "$work/arena.elisa" > "$work/log" 2>&1 ||
  fail "arena_type: refused with the internals allowed: $(grep -v warning "$work/log" | head -1)"
status=0; "$work/arena_allowed" || status=$?
[ "$status" -eq 7 ] || fail "arena_type: exited $status with the internals allowed, expected 7"

refused in_region_parameter '`in OWNER:` over a region is internal to the standard library' <<'PROGRAM'
def fill[@r](count: i64) -> darray[i64] @r:
    values: mutable darray[i64] @r = []
    in r:
        for value in 0..<count |values|:
            values.push(value)
    values

def main() -> i64:
    region scratch(4096):
        values: darray[i64] @scratch = fill[scratch](7)
        return values.count.i64()
    0
PROGRAM
refused in_region_block '`in OWNER:` over a region is internal to the standard library' <<'PROGRAM'
def main() -> i64:
    region scratch(4096):
        in scratch:
            values: darray[i64] = [1, 2, 3]
            return values.count.i64()
    0
PROGRAM

# A region block and an `@r` annotation are the forms user code writes.
cat > "$work/regions.elisa" <<'PROGRAM'
def fill[@r](count: i64) -> darray[i64] @r:
    values: mutable darray[i64] @r = []
    for value in 0..<count |values|:
        values.push(value)
    values

def main() -> i64:
    region scratch(4096):
        values: darray[i64] @scratch = fill[scratch](7)
        return values.count.i64()
    0
PROGRAM
"$ELISAC" -O0 -emit exe -o "$work/regions" "$work/regions.elisa" > "$work/log" 2>&1 || fail "regions: rejected: $(grep -v warning "$work/log" | head -1)"
status=0; "$work/regions" || status=$?
[ "$status" -eq 7 ] || fail "regions: exited $status, expected 7"
echo "std internals refused smoke OK: user code may not name Arena or write an in-block over a region; region blocks and annotations are unaffected"
