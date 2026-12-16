#!/usr/bin/env bash
# A parameter shadows a global const of the same name, and a `global mutable` is never a
# constant: neither may make a guarded call "provably" violate a precondition.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
check() {
  printf '%s' "$2" > "$WORK/p.elisa"
  out="$("$STAGE1" -emit obj -O0 -o "$WORK/p.o" "$WORK/p.elisa" 2>&1 || true)"
  if grep -q 'precondition of "scale" is violated' <<< "$out"; then got=yes; else got=no; fi
  [[ "$got" == "$1" ]] || { echo "precondition global shadow smoke FAIL: expected violation=$1 for:"; cat "$WORK/p.elisa"; exit 1; } >&2
}
body=$'def scale(distance: i64, edge: i64) -> i64:\n    requires edge >= 1\n    distance / edge\n\ndef use(edge: i64) -> i64:\n    return 0 if edge < 1\n    scale(4, edge)\n\ndef main() -> i32:\n    return 0 if use(2) == 2\n    return 1\n'
check no  $'global mutable edge: i64 = 0\n\n'"$body"
check no  $'const edge: i64 = 0\n\n'"$body"
check yes $'def scale(distance: i64, edge: i64) -> i64:\n    requires edge >= 1\n    distance / edge\n\ndef use() -> i64:\n    x: i64 = scale(4, 0)\n    return x\n\ndef main() -> i32:\n    return 0\n'
# The first clause combines a generic with an ordinary argument. The second
# relates two generic values, independently of the caller's runtime width.
cat > "$WORK/p.elisa" <<'ELISA'
def piece[Lanes: usize, Size: usize](width: usize) -> usize:
    requires Lanes <= width
    requires Size == 4 * Lanes
    return width

def pair[Count: usize](first: usize, second: usize) -> usize:
    requires Count <= first
    return second

def main() -> i32:
    result = pair[8](second: 1, first: 9)
    return 2 if result != 1
    width = piece[16, 64](16)
    return 0 if width == 16 else 1
ELISA
"$STAGE1" -O2 -emit obj -o "$WORK/p.o" "$WORK/p.elisa"
"${CC:-cc}" "$WORK/p.o" "${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}" -lm -lpthread -o "$WORK/p"
"$WORK/p"
reject_specialization() {
  sed "$2" "$WORK/p.elisa" > "$WORK/bad.elisa"
  if "$STAGE1" -emit obj -O0 -o "$WORK/bad.o" "$WORK/bad.elisa" > "$WORK/log" 2>&1; then
    echo "accepted invalid specialization of $1" >&2
    exit 1
  fi
  grep -Fq "precondition of \"$1\" is violated" "$WORK/log" || { cat "$WORK/log" >&2; exit 1; }
}
reject_specialization piece 's/16, 64](16)/16, 63](16)/'
reject_specialization piece 's/16, 64](16)/16, 64](15)/'
reject_specialization pair 's/second: 1, first: 9/second: 9, first: 1/'
echo "precondition global shadow smoke OK" >&2
