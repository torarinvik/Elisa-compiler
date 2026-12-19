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
echo "owned region smoke OK: a returned region is emptied before its frame frees it; values built after a bare region live in it and die with it"
