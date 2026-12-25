#!/usr/bin/env bash
# What a function stores through its parameters is also read inside a loop or a block that gives a
# value, statement by statement. All names in such a loop used to count as stored in each other: a
# handler that takes `mutable Tape&`, asked in a loop, was refused although nothing is stored. A
# loop that does store the view stays refused.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/value_block_store_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/value-block-store.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failed=0
wrong() { failed=$((failed + 1)); echo "value block store smoke FAIL: $1" >&2; }

tape='struct Marks:
    seen: view[u32]
struct Tape:
    marks: mutable Marks
    position: mutable usize'

# A program whose static handler answers with BODY, asked in a loop.
asked_in_a_loop() {
    cat <<ELISA
$tape
effect Turns:
    def answered(actions: mutable view[u32]) -> bool
handler static FromTape(tape: mutable Tape&) for Turns:
    def answered(actions: mutable view[u32]) -> bool:
$1
        true
def practise(chosen: mutable view[u32], turns: mutable view[u64]) -> bool can[Turns, Abort.Panic]:
    for turn in 0..<8 |turns| -> true:
        return false if not Turns.answered(chosen)
        turns[0] <- turn.u64()
def practised() -> usize can[Turns, Abort.Panic]:
    chosen: mutable u32[4] = []
    done: mutable u64[1] = []
    _ = practise(chosen[:], done[:])
    done[0].usize()
def main() -> i32 can[Abort.Panic]:
    marks: u32[2] = [1, 2]
    tape: mutable Tape = Tape{marks: Marks{seen: marks[:]}, position: 0}
    can Turns with FromTape(&tape):
        return practised().i32() - 7
ELISA
}

# A program whose function `practise`, given a local array, has BODY.
practising() {
    cat <<ELISA
$tape
def answered(tape: mutable Tape&, actions: mutable view[u32]) -> bool:
    tape.position <- actions.len
    true
def keeps(tape: mutable Tape&, actions: mutable view[u32]) -> bool:
    tape.marks <- Marks{seen: actions}
    true
def practise(tape: mutable Tape&, chosen: mutable view[u32], turns: mutable view[u64]) -> bool can[Abort.Panic]:
$1
def practised(tape: mutable Tape&) -> usize can[Abort.Panic]:
    chosen: mutable u32[4] = []
    done: mutable u64[1] = []
    _ = practise(tape, chosen[:], done[:])
    done[0].usize()
def main() -> i32 can[Abort.Panic]:
    marks: u32[2] = [1, 2]
    tape: mutable Tape = Tape{marks: Marks{seen: marks[:]}, position: 0}
    practised(&tape).i32() - 7
ELISA
}

# The program NAME on stdin is taken, and ends with 0.
runs() {
    cat > "$work/$1.elisa"
    local level status
    for level in O0 O2; do
        status=0
        "$ELISAC" "-$level" -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/said" 2>&1 || { wrong "$1 -$level: $(grep -v warning: "$work/said" | head -2)"; return; }
        "$work/$1" || status=$?
        [[ "$status" == 0 ]] || wrong "$1 -$level: exit $status"
    done
}

# The program NAME on stdin is refused, since the caller's array would be kept.
refused() {
    cat > "$work/$1.elisa"
    if ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/$1.elisa" > "$work/said" 2>&1; then
        wrong "$1 was taken"
    else
        grep -q 'value escapes its inferred region via store into longer-lived storage' "$work/said" || wrong "$1: $(grep -v warning: "$work/said" | head -2)"
    fi
}

runs asked < <(asked_in_a_loop '        tape.position <- actions.len')
refused asked_and_kept < <(asked_in_a_loop '        tape.marks <- Marks{seen: actions}')
runs loop_value < <(practising '    for turn in 0..<8 |turns| -> true:
        return false if not answered(tape, chosen)
        turns[0] <- turn.u64()')
runs discarded_answer < <(practising '    turns[0] <- 7
    _ = answered(tape, chosen)
    true')
runs block_value < <(practising '    turns[0] <- 7
    done: bool = |tape|
        actions = chosen
        answered(tape, actions)
    done')
refused loop_value_kept < <(practising '    for turn in 0..<8 |turns| -> true:
        return false if not keeps(tape, chosen)
        turns[0] <- turn.u64()')
refused loop_store < <(practising '    for turn in 0..<8 |turns| -> true:
        tape.marks <- Marks{seen: chosen}
        turns[0] <- turn.u64()')
refused block_value_kept < <(practising '    done: bool = |tape|
        actions = chosen
        keeps(tape, actions)
    done')
refused nested_store < <(practising '    done: bool = |tape, turns|
        for turn in 0..<8 |turns| -> true:
            if turn == 3:
                part: view[u32] = chosen[1:3]
                tape.marks <- Marks{seen: part}
    done')

[[ "$failed" == 0 ]] || exit 1
echo 'value block store smoke OK'
