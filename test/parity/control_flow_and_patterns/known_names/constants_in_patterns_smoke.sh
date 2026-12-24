#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The name of a constant in a pattern compares with the constant, wherever it stands. In a column
# of `match first, second:`, in a field and in a payload it gave what is matched a new name, so
# that such an arm took every value.
#
# Usage: test/parity/control_flow_and_patterns/known_names/constants_in_patterns_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/constants-in-patterns.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "constants in patterns smoke FAIL: $*" >&2; exit 1; }

# runs NAME: `main` of the program on standard input gives 0 at both levels.
runs() {
    local name="$1" level status
    cat > "$work/$name.elisa"
    for level in -O0 -O2; do
        "$ELISAC" "$level" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/out.txt" 2>&1 ||
            fail "$name does not build at $level: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
        cc $ELISA_LINK_EXE_FLAGS "$work/$name.o" "$RUNTIME" -o "$work/$name" -lm -lpthread
        status=0
        "$work/$name" || status=$?
        [[ "$status" == 0 ]] || fail "$name ends with $status at $level"
    done
}

runs columns <<'PROGRAM'
const LOW: i64 = 3
const HIGH: i64 = LOW + 4

def place(first: i64, second: i64) -> i64:
    match first, second:
        LOW, HIGH: 1
        LOW, other: 10 + other
        _, LOW or HIGH: 2
        _, _: 0

def chosen(first: i64, second: i64) -> i64:
    found: mutable i64 = 0
    match first, second:
        LOW, HIGH: found <- 1
        HIGH, 1: found <- 2
        _, _: found <- 9
    found

def main() -> i32:
    return 1 if place(3, 7) != 1 or place(3, 5) != 15
    return 2 if place(1, 3) != 2 or place(1, 7) != 2 or place(1, 1) != 0
    return 3 if chosen(3, 7) != 1 or chosen(7, 1) != 2 or chosen(1, 1) != 9
    0
PROGRAM

runs parts <<'PROGRAM'
const ORIGIN: i64 = 0
const LIMIT: i64 = ORIGIN + 9

struct Point:
    across: i64
    down: i64

enum Shape:
    Dot(place: i64)
    Line(start: i64, end: i64)

def described(point: Point) -> i64:
    match point:
        Point{across: ORIGIN, down: LIMIT}: 1
        Point{across: LIMIT, down}: 10 + down
        Point{_}: 0

def measured(shape: Shape) -> i64:
    match shape:
        Shape.Dot(LIMIT): 1
        Shape.Dot(place): 100 + place
        Shape.Line(ORIGIN, end): end
        Shape.Line(start, LIMIT): 50 + start
        Shape.Line(_, _): 7

def main() -> i32:
    return 1 if described(Point{across: 0, down: 9}) != 1 or described(Point{across: 9, down: 2}) != 12
    return 2 if described(Point{across: 1, down: 9}) != 0 or described(Point{across: 0, down: 8}) != 0
    return 3 if measured(Shape.Dot(9)) != 1 or measured(Shape.Dot(4)) != 104
    return 4 if measured(Shape.Line(0, 5)) != 5 or measured(Shape.Line(2, 9)) != 52 or measured(Shape.Line(2, 2)) != 7
    0
PROGRAM

# Texts, characters, truth values, numbers with a fraction and numbers below zero.
runs kinds <<'PROGRAM'
const GREETING: sview = "hello"
const COMMA: char = ','
const SPACE: u8 = 32
const CERTAIN: bool = true
const HALF: f64 = 0.5
const BELOW: i64 = -4

def word(text: sview) -> i64:
    match text:
        GREETING: 1
        "bye": 2
        _: 0

def letter(character: char) -> i64:
    match character:
        COMMA: 1
        _: 0

def byte(value: u8) -> i64:
    match value:
        SPACE: 1
        _: 0

def sign(value: i64) -> i64:
    match value:
        BELOW: 1
        _: 0

def mixed(text: sview, sure: bool, share: f64) -> i64:
    match text, sure, share:
        GREETING, CERTAIN, HALF: 1
        GREETING, _, _: 2
        _, CERTAIN, _: 3
        _, _, _: 0

def main() -> i32:
    return 1 if word("hello") != 1 or word("bye") != 2 or word("other") != 0
    return 2 if letter(',') != 1 or letter('a') != 0
    return 3 if byte(32) != 1 or byte(33) != 0
    return 4 if sign(-4) != 1 or sign(4) != 0
    return 5 if mixed("hello", true, 0.5) != 1 or mixed("hello", true, 0.25) != 2
    return 6 if mixed("bye", true, 0.5) != 3 or mixed("bye", false, 0.5) != 0
    0
PROGRAM

# The nearest declaration is meant, then a selective import, then a wildcard import, and a
# constant may be declared after the pattern.
runs scopes <<'PROGRAM'
module Colors:
    public:
        const FIRST: i64 = 1
        const SECOND: i64 = 2

module Sizes:
    public:
        const FIRST: i64 = 10
        const THIRD: i64 = 30

module Painter:
    using Colors
    using Sizes::THIRD

    public:
        def looked_up(first: i64, second: i64) -> i64:
            match first, second:
                FIRST, SECOND: 1
                THIRD, LAST: 2
                _, _: 0

        module Inner:
            public:
                const FIRST: i64 = 5

                def looked_up(first: i64, second: i64) -> i64:
                    match first, second:
                        FIRST, SECOND: 1
                        _, _: 0

const LAST: i64 = 40

def main() -> i32:
    return 1 if Painter::looked_up(1, 2) != 1 or Painter::looked_up(10, 2) != 0
    return 2 if Painter::looked_up(30, 40) != 2 or Painter::looked_up(30, 41) != 0
    return 3 if Painter::Inner::looked_up(5, 2) != 1 or Painter::Inner::looked_up(1, 2) != 0
    0
PROGRAM

runs tables <<'PROGRAM'
const LOW: i64 = 3
const HIGH: i64 = 7

def level(value: i64) -> i64:
    when value:
        LOW -> 1
        HIGH -> 2
        _ -> 0

def both(first: i64, second: i64) -> i64:
    when first, second:
        LOW, HIGH -> 1
        LOW, LOW | 4 -> 2
        _, _ -> 0

def main() -> i32:
    return 1 if level(3) != 1 or level(7) != 2 or level(4) != 0
    return 2 if both(3, 7) != 1 or both(3, 3) != 2 or both(3, 4) != 2 or both(7, 7) != 0
    0
PROGRAM

# An error of a `catch` is named by its bare variant, also where a constant has that name.
runs caught <<'PROGRAM'
const Missing: i64 = 4

error Fault:
    Missing
    Broken(code: i64)

def found(number: i64) -> i64 error[Fault]:
    raise Fault.Missing if number == 1
    raise Fault.Broken(number) if number > 1
    number

def answer(number: i64) -> i64:
    catch found(number):
        value: value
        Missing: 10
        Fault.Broken(code): 30 + code

def main() -> i32:
    return 1 if answer(0) != 0 or answer(1) != 10
    return 2 if answer(4) != 34
    0
PROGRAM
# The first arm of a `catch` names the result, also with the name of a type, and the names of the
# language's own collections are free in every pattern.
runs names_of_types <<'PROGRAM'
error Lost:
    Gone

struct Row:
    number: i64

struct Kept:
    values: darray[i64]

enum Shape:
    Dot
    Round(size: i64)

def row(number: i64) -> Row error[Lost]:
    raise Lost.Gone if number < 0
    Row{number: number}

def kept(number: i64) -> Kept error[Lost] can[Abort.Panic, Memory.Allocate]:
    raise Lost.Gone if number < 0
    Kept{values: [number, number]}

def moved(number: i64) -> Kept error[Lost] can[Abort.Panic, Memory.Allocate]:
    catch kept(number):
        set: return move set
        error _: raise Lost.Gone

def total(number: i64) -> i64 can[Abort.Panic, Memory.Allocate]:
    catch moved(number):
        dict: return dict.values[0] + dict.values[1]
        error _: return -1

def viewed(number: i64) -> i64:
    catch row(number):
        view: return view.number
        error _: return -1

def named(number: i64) -> i64:
    catch row(number):
        Row: return Row.number
        error _: return -1

def chosen(number: i64) -> i64:
    found: Row = catch row(number):
        array: array
        error _: Row{number: 50}
    found.number

def size(shape: Shape) -> i64:
    match shape:
        Shape.Round(set): set
        Shape.Dot: 0

def field(number: i64) -> i64:
    match Row{number: number}:
        Row{number: darray}: darray + 1

def tested(shape: Shape) -> i64:
    return dict if shape is Shape.Round(dict)
    0

def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    return 1 if total(4) != 8 or total(-1) != -1
    return 2 if viewed(5) != 5 or viewed(-1) != -1
    return 3 if named(6) != 6 or named(-1) != -1
    return 4 if chosen(7) != 7 or chosen(-1) != 50
    return 5 if size(Shape.Round(8)) != 8 or size(Shape.Dot) != 0
    return 6 if field(9) != 10
    return 7 if tested(Shape.Round(3)) != 3 or tested(Shape.Dot) != 0
    0
PROGRAM
echo "constants in patterns smoke OK: the name of a constant compares, in every part of a pattern"
