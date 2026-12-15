#!/usr/bin/env bash
# `return move xs` of a local array, and a temporary array returned by a generic function.
#
# A moved array hands over its own storage, so it may be returned whatever it holds, unless
# its elements are strings or views, which may point at storage that stays behind. The caller
# of a generic function that returns an array needs a region for it, even where the array is
# only a temporary: without one the callee allocated from a null arena and crashed.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/moved_array_return_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/moved-array.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "moved array return smoke FAIL: $1" >&2; exit 1; }

# Builds standard input at -O0 and -O2 and expects each program to exit with 4.
runs() {
  local name="$1" level status
  cat > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; "$work/$name" || status=$?
    [ "$status" -eq 4 ] || fail "$name $level: exited $status, expected 4"
  done
}
# Expects standard input to be refused before code generation.
refused() {
  local name="$1"
  cat > "$work/$name.elisa"
  if "$ELISAC" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/log" 2>&1; then fail "$name: accepted"; fi
  grep -qE "$name.elisa:[0-9]+:[0-9-]+(:[0-9]+)?: " "$work/log" || fail "$name: no diagnostic: $(head -1 "$work/log")"
}

runs generic_struct_elements <<'PROGRAM'
struct Box[Value]:
    number: Value

def built[Value](number: Value) -> darray[Box[Value]]:
    kept: mutable darray[Box[Value]] = []
    kept.push(Box[Value]{number: number})
    move kept

def main() -> i64:
    for box in built(4.i64()) |total: mutable i64 = 0| -> total:
        total += box.number
PROGRAM
runs linear_elements <<'PROGRAM'
linear struct Token[Value]:
    number: Value

def single[Value](number: Value) -> darray[Token[Value]]:
    kept: mutable darray[Token[Value]] = []
    kept.push(Token[Value]{number: number})
    move kept

def main() -> i64:
    for token in single(4.i64()) |total: mutable i64 = 0| -> total:
        total += token.number
        _ = move token
PROGRAM
runs nested_arrays <<'PROGRAM'
def built() -> darray[darray[i64]]:
    kept: mutable darray[darray[i64]] = []
    row: mutable darray[i64] = []
    row.push(4)
    kept.push(row)
    move kept

def main() -> i64:
    kept: darray[darray[i64]] = built()
    kept[0][0]
PROGRAM
runs generic_temporary <<'PROGRAM'
def single[Value](number: Value) -> darray[Value]:
    [number]

def main() -> i64:
    single(4.i64())[0]
PROGRAM
refused local_text <<'PROGRAM'
def built() -> darray[sview]:
    kept: mutable darray[sview] = []
    row: mutable darray[u8] = []
    row.push(52)
    kept.push(row.as_sview())
    move kept

def main() -> i64:
    built()[0].len.i64()
PROGRAM
refused local_view <<'PROGRAM'
def built() -> darray[view[i64]]:
    kept: mutable darray[view[i64]] = []
    row: mutable darray[i64] = []
    row.push(4)
    kept.push(row[0..<1])
    move kept

def main() -> i64:
    built()[0][0]
PROGRAM
echo "moved array return smoke OK: 4 owned arrays returned and read at -O0 and -O2, 2 arrays of borrows refused"
