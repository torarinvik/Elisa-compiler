#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `match` that takes a value apart: a struct, a tuple, a bool or several columns. Each program
# returns 0 or the number of the form that goes another way, at -O0 and at -O2. Stage0 compiles
# the first two as well; it does not take a bool or a struct behind a reference.
#
# What leaves a value out, has an arm that a bool cannot have, or matches a call that may raise is
# refused with a message.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
source "$ROOT/test/parity/shared/assertions.sh"
FIXTURES="$ROOT/test/repro/control_flow_and_patterns/matching_by_parts"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/match-by-parts.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "match by parts smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link with"

runs() { # runs COMPILER PROGRAM
    local level status
    for level in -O0 -O2; do
        "$1" -emit obj "$level" -o "$WORK/program.o" "$FIXTURES/$2.elisa" > "$WORK/log" 2>&1 ||
            fail "$1 $level refused $2: $(grep -v warning "$WORK/log" | head -3)"
        "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME" ||
            fail "$1 $level: $2 does not link"
        status=0
        "$WORK/program" || status=$?
        [[ "$status" == 0 ]] || fail "$1 $level: form $status of $2 goes another way"
    done
}
runs "$ELISACORE_BIN" match_by_parts
runs "$ELISACORE_BIN" alternatives_and_guards
runs "$ELISACORE_BIN" overload_that_raises
runs "$STAGE1" match_by_parts
runs "$STAGE1" alternatives_and_guards
runs "$STAGE1" match_of_bools_and_references
runs "$STAGE1" overload_that_raises

# An arm that takes only some values of its variant: what the arms leave out stops the program, in
# each form that a `match` has.
stops() { # stops NAME, the body of `taken` on standard input
    local level status
    { cat <<'PROGRAM'
enum Step:
    Rest
    Move(kind: i64, length: i64)
    Turn(back: Back)

enum Back:
    Left
    Right

packed enum Node:
    Leaf(value: i64)
    Pair(first: i64, second: i64)

def taken(step: Step) -> i64:
PROGRAM
        cat
        cat <<'PROGRAM'

def main() -> i32:
    (taken(Step.Move(1, 7)) * 0).i32()
PROGRAM
    } > "$WORK/$1.elisa"
    for level in -O0 -O2; do
        "$STAGE1" -emit obj "$level" -o "$WORK/program.o" "$WORK/$1.elisa" > "$WORK/log" 2>&1 ||
            fail "$level refused $1: $(grep -v warning "$WORK/log" | head -3)"
        "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME" ||
            fail "$level: $1 does not link"
        status=0
        "$WORK/program" > "$WORK/log" 2>&1 || status=$?
        [[ "$status" -gt 128 ]] || fail "$level: $1 runs on with status $status"
    done
}
stops statement <<'PROGRAM'
    match step:
        Step.Rest: return 3
        Step.Move(_, 4): return 5
        Step.Turn(_): return 6
PROGRAM
stops assigned <<'PROGRAM'
    found: i64 = match step:
        Step.Rest: 3
        Step.Move(_, 4): 5
        Step.Turn(_): 6
    found
PROGRAM
stops within_an_expression <<'PROGRAM'
    1 + match step:
        Step.Rest: 3
        Step.Move(_, 4): 5
        Step.Turn(_): 6
PROGRAM
stops variant_within <<'PROGRAM'
    found: i64 = match step:
        Step.Rest: 3
        Step.Move(_, 4): 5
        Step.Turn(Back.Left | Back.Right): 6
    found
PROGRAM
stops packed <<'PROGRAM'
    region nodes(4096):
        store: Node.Store[Local] = Node.Store(nodes)
        in store:
            node: Node = new Node.Pair(first: step.length_of(), second: 7)
            match node:
                Node.Leaf(value): return value
                Node.Pair(first, 4): return first
    0

def length_of(step: Step) -> i64:
    match step:
        Step.Move(_, length): length
        _: 0
PROGRAM

# Where every case has its arm, nothing is left to stop the program.
cat > "$WORK/every_case.elisa" <<'PROGRAM'
enum Step:
    Rest
    Move(length: i64)

const enum Side:
    Left
    Right

def taken(step: Step, side: Side) -> i64:
    first: i64 = match step:
        Step.Rest: 3
        Step.Move(length): length
    second: i64 = match side:
        Side.Left: 1
        Side.Right: 2
    first ^ second

def main() -> i32:
    (taken(Step.Move(2), Side.Right)).i32()
PROGRAM
"$STAGE1" -emit llvm -O0 -o "$WORK/every_case.ll" "$WORK/every_case.elisa" > "$WORK/log" 2>&1 ||
    fail "every_case is refused: $(grep -v warning "$WORK/log" | head -3)"
sed -n '/define.*taken/,/^}/p' "$WORK/every_case.ll" > "$WORK/taken.ll"
grep -q unreachable "$WORK/taken.ll" || fail "every_case has no unreachable end"
must_fail grep -q trap "$WORK/taken.ll"

refused() { # refused NAME MESSAGE, the program on standard input
    cat > "$WORK/$1.elisa"
    if "$STAGE1" -emit check "$WORK/$1.elisa" > "$WORK/log" 2>&1; then
        fail "$1 is accepted"
    fi
    grep -qF "$2" "$WORK/log" || fail "$1 is refused with another message: $(head -3 "$WORK/log")"
}
refused half_a_bool 'non-exhaustive bool match expression; add a final _ arm' <<'PROGRAM'
def pick(ready: bool) -> i64:
    result: i64 = match ready:
        true: 1
    result
PROGRAM
refused guarded_bool 'non-exhaustive bool match expression; add a final _ arm' <<'PROGRAM'
def pick(ready: bool, number: i64) -> i64:
    result: i64 = match ready:
        true: 1
        false if number > 3: 2
    result
PROGRAM
refused part_of_a_struct 'non-exhaustive struct match expression; add a final _ arm' <<'PROGRAM'
struct Pair:
    left: i64
    right: i64

def pick(pair: Pair) -> i64:
    result: i64 = match pair:
        Pair{left: 3, right}: right
        Pair{left, right} if left > right: left
    result
PROGRAM
refused part_of_a_tuple 'non-exhaustive tuple match expression; add a final _ arm' <<'PROGRAM'
def two(number: i64) -> (first: i64, second: i64):
    (number, number + 1)

def pick(number: i64) -> i64:
    result: i64 = match two(number):
        1, second: second
    result
PROGRAM
refused cases_of_an_element 'non-exhaustive match over "Step"; missing variants: Step.Move, Step.Turn' <<'PROGRAM'
enum Step:
    Rest
    Move(length: i64)
    Turn(back: bool)

def taken(steps: view[Step]) -> i64:
    match steps[0]:
        Step.Rest: return 3
    0
PROGRAM
refused number_for_a_bool 'top-level bool match arm must use true, false or _' <<'PROGRAM'
def pick(ready: bool) -> i64:
    match ready:
        1: 1
        _: 2
PROGRAM
refused other_struct_within 'struct pattern expects struct "Size", got "Pair"' <<'PROGRAM'
struct Pair:
    left: i64
    right: i64

struct Size:
    width: i64

struct Named:
    pair: Pair

def pick(named: Named) -> i64:
    match named:
        Named{pair: Size{width}}: width
        _: 0
PROGRAM
UNTRIED='"judged" may raise Trouble, for which a `match` has no arm; write `match try` to match the value, or `catch` to handle the error as well'
FALLIBLE='error Trouble:
    Stopped

def judged(number: i64) -> i64 error[Trouble]:
    raise Trouble.Stopped if number == 9
    number
'
refused untried_statement "$UNTRIED" <<PROGRAM
$FALLIBLE
def pick(number: i64) -> i64:
    match judged(number):
        1: return 1
        _: return 2
PROGRAM
refused untried_value "$UNTRIED" <<PROGRAM
$FALLIBLE
def pick(number: i64) -> i64 error[Trouble]:
    result: i64 = match judged(number):
        1: 1
        _: 2
    result
PROGRAM
refused untried_function_value "${UNTRIED/judged/form}" <<PROGRAM
$FALLIBLE
def pick(form: fn(i64) -> i64 error[Trouble], number: i64) -> i64:
    match form(number):
        1: return 1
        _: return 2
PROGRAM
echo "match by parts smoke OK: 3 programs at -O0 and -O2, 5 stopped, 10 refused"
