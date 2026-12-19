#!/usr/bin/env bash
# Regions that change owner: a region returned to the caller with `return move r`.
#
# A moved region leaves its local empty, so the free that the frame still runs at its exit
# releases nothing that left with the move. Before, the frame freed the region it had just
# handed over, and the caller kept a region whose blocks were already released.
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
echo "owned region smoke OK: a returned region is emptied before its frame frees it"
