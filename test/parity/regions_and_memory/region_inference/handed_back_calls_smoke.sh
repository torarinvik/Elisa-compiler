#!/usr/bin/env bash
# A function that takes an array by value and hands it back shares its caller's region with it,
# also where the array goes through several such calls in one expression, as an argument, as a
# receiver or in both values of a choice. What the calls add is right and stays right after other
# memory was used. An array that is not handed back is still refused.
#
# Usage: test/parity/regions_and_memory/region_inference/handed_back_calls_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/handed-back-calls.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "handed back calls smoke FAIL: $1" >&2; exit 1; }

cat > "$work/prelude" <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

def with_byte(out: mutable darray[u8], byte: u8) -> darray[u8] can[Memory.Allocate]:
    out <- out.push(byte)
    out

def word(out: mutable darray[u8], value: i64) -> darray[u8] can[Memory.Allocate]:
    for offset in 0..<4 |out| -> out:
        out.push(((value >> (8 * offset)) & 255).u8())

PROGRAM

{ cat "$work/prelude"
  cat <<'PROGRAM'
def nested(out: mutable darray[u8], count: i64) -> darray[u8] can[Memory.Allocate]:
    word(with_byte(out, 40), count)

def deeper(out: mutable darray[u8], count: i64) -> darray[u8] can[Memory.Allocate]:
    with_byte(word(with_byte(out, 40), count), 41)

def chosen(out: mutable darray[u8], short: bool) -> darray[u8] can[Memory.Allocate]:
    with_byte(out, 42) if short else with_byte(word(with_byte(out, 43), 1), 44)

def early(out: mutable darray[u8], short: bool) -> darray[u8] can[Memory.Allocate]:
    return word(with_byte(out, 45), 1) if short
    with_byte(word(with_byte(out, 46), 1), 47)

def of_receiver(out: mutable darray[u8], count: i64) -> darray[u8] can[Memory.Allocate]:
    out.with_byte(48).word(count)

def text(out: mutable darray[u8], contents: view[u8]) -> darray[u8] can[Memory.Allocate, Abort.Panic]:
    for byte in contents |out: mutable darray[u8] = word(with_byte(out, 117), contents.len.i64())| -> out:
        out.push(byte)

def noise() -> usize can[Memory.Allocate]:
    other: darray[darray[u8]] = [[7 for _ in 0..<100] for _ in 0..<50]
    (sum + row.count for row in other with sum: usize = 0)

# Each function adds to what the ones before it made: the sum tells the bytes.
def all(turns: usize) -> bool can[Memory.Allocate, Abort.Panic]:
    three: u8[3] = [1, 2, 3]
    out: mutable darray[u8] = []
    for turn in 0..<turns |out|:
        out <- nested(out, 1)
        out <- deeper(out, 1)
        out <- chosen(out, turn % 2 == 0)
        out <- early(out, turn % 2 == 0)
        out <- of_receiver(out, 1)
        out <- text(out, three[:])
    sum: usize = (sum + byte.usize() for byte in out with sum: usize = 0)
    pairs: usize = turns / 2
    noise() == 5000 and out.count == pairs * 66 and sum == pairs * (2 * (41 + 82 + 49 + 126) + 42 + 88 + 46 + 94)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    0 if all(2) and all(60) else 1
PROGRAM
} > "$work/right.elisa"
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/right" "$work/right.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "nested calls are refused at $level"; }
  "$work/right" || fail "nested calls are wrong at $level"
done

for body in 'with_byte(out, 1).count' 'word(with_byte(out, 1), 2).count'; do
  { cat "$work/prelude"
    printf 'def counted(out: mutable darray[u8]) -> usize can[Memory.Allocate]:\n    %s\n' "$body"
  } > "$work/wrong.elisa"
  ! "$ELISAC" -emit check "$work/wrong.elisa" > "$work/log" 2>&1 || fail "accepted: $body"
  grep -q 'cannot infer the region of parameter' "$work/log" ||
    { grep -v warning "$work/log" >&2; fail "refused for another reason: $body"; }
done
echo "handed back calls smoke PASS"
