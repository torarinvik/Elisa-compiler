#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An operator between elements of a list written out where it is read, `[first, second][0] > 5`. The
# operands had no type, so the operator was that of `i64`: an unsigned comparison, division or shift
# answered wrongly, and one of fractions gave invalid LLVM IR.
#
# Usage: test/parity/backend_and_llvm/declines_and_verification/literal_element_operands_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/literal-element.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cat > "$work/operands.elisa" <<'EOF'
struct Metres:
    amount: u64
def above(a: u64, b: u64) -> bool can[Memory.Allocate, Abort.Panic]:
    [a, b][0] > [a, b][1]
def above_number(a: u64, b: u64) -> bool can[Memory.Allocate, Abort.Panic]:
    [a, b][0] > 5
def quotient(a: u64, b: u64) -> u64 can[Memory.Allocate, Abort.Panic]:
    [a, b][0] / [a, b][1]
def halved(a: u64, b: u64) -> bool can[Memory.Allocate, Abort.Panic]:
    [a, b][0] / 2 == 9000000000000000000
def shifted(a: u64, b: u64) -> bool can[Memory.Allocate, Abort.Panic]:
    [a, b][0] >> 1 == 9000000000000000000
def fractions(a: f64, b: f64) -> bool can[Memory.Allocate, Abort.Panic]:
    [a, b][0] < [a, b][1]
def narrow(a: u32, b: u32) -> bool can[Memory.Allocate, Abort.Panic]:
    ([a, b])[0] > 5
def converted(a: u32, b: u32) -> i64 can[Memory.Allocate, Abort.Panic]:
    [a, b][0].i64()
def nested(a: u64) -> bool can[Memory.Allocate, Abort.Panic]:
    [[a, a], [a, a]][1][0] > 5
def of_structs(a: Metres, b: Metres) -> bool can[Memory.Allocate, Abort.Panic]:
    [a, b][0].amount > [a, b][1].amount
def after_a_number(a: u64) -> bool can[Memory.Allocate, Abort.Panic]:
    [1, a][1] > 5
def numbers() -> bool can[Memory.Allocate, Abort.Panic]:
    [1, 2][0] < [1, 2][1]
def beside_a_fraction(a: f32) -> bool can[Memory.Allocate, Abort.Panic]:
    # A list that begins with a fraction written out holds `f64`, one that begins with an `f32` holds that.
    [0.1, a][0] != 0.1.f32() and [a, 0.1][1] == 0.1.f32()
def whole_and_fraction() -> bool can[Memory.Allocate, Abort.Panic]:
    [1, 0.5][1] < [1, 0.5][0]
def lanes_of[Lanes: usize](limit: usize) -> usize:
    2 * Lanes + 1 if Lanes == 4 and Lanes > limit else 0
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    large: u64 = 18000000000000000000
    return 1 if not above(large, 1)
    return 2 if not above_number(large, 1)
    return 3 if quotient(large, 2) != 9000000000000000000
    return 4 if not halved(large, 1)
    return 5 if not shifted(large, 1)
    return 6 if not fractions(0.25, 0.5)
    return 7 if not narrow(4000000000, 1)
    return 8 if converted(4000000000, 1) != 4000000000
    return 9 if not nested(large)
    return 10 if not of_structs(Metres{amount: large}, Metres{amount: 1})
    return 11 if not numbers()
    return 12 if not after_a_number(large)
    return 13 if not beside_a_fraction(0.25)
    return 14 if not whole_and_fraction()
    return 15 if lanes_of[4](3) != 9
    0
EOF
for level in -O0 -O2; do
  if ! "$ELISAC" $level -emit obj -o "$work/operands.o" "$work/operands.elisa" > "$work/out.txt" 2>&1; then
    echo "literal element operands smoke FAIL: $level: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)" >&2
    exit 1
  fi
  cc $ELISA_LINK_EXE_FLAGS "$work/operands.o" "$RUNTIME" -o "$work/operands"
  "$work/operands" || { echo "literal element operands smoke FAIL: $level: exited $?; the number names the function that answered wrongly" >&2; exit 1; }
done
echo "literal element operands smoke OK"
