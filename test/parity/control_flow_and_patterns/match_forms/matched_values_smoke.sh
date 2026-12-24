#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `match first, second:` and `match node in store:` give a value too, wherever a value may stand.
#
# Usage: test/parity/control_flow_and_patterns/match_forms/matched_values_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/matched-values.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "matched values smoke FAIL: $*" >&2; exit 1; }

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
def named(first: i64, second: i64) -> i64:
    result: i64 = match first, second:
        1, 2: 5
        _, other: other
    result

def returned(first: i64, sure: bool) -> i64:
    return match first, sure:
        1, true: 5
        number, false if number > 3: number
        _, _: 0

def twice(value: i64) -> i64: value * 2

def passed(first: i64, second: i64) -> i64:
    twice((match first, second:
        1, _:
            doubled: i64 = second + second
            doubled
        _, _: 7
    ))

def stored(first: i64, second: i64) -> i64:
    result: mutable i64 = 0
    result <- match first, second:
        1, 2: 5
        _, _: 6
    result

def main() -> i32:
    return 1 if named(1, 2) != 5 or named(2, 9) != 9
    return 2 if returned(1, true) != 5 or returned(4, false) != 4 or returned(2, false) != 0
    return 3 if passed(1, 3) != 12 or passed(2, 3) != 14
    return 4 if stored(1, 2) != 5 or stored(1, 3) != 6
    0
PROGRAM

runs nodes <<'PROGRAM'
packed enum Term:
    Number(value: i64)
    Sum(left: Term, right: Term)
    Nothing

def typed(node: Term, store: Term.Store[Local]) -> i64:
    total: i64 = match node in store:
        Term.Number(value): value
        Term.Sum(left, right): 100
        Term.Nothing: 0
    total

def untyped(node: Term, store: Term.Store[Local]) -> i64:
    place = match node in store:
        Term.Nothing: 7
        Term.Number(value): value + 1
        Term.Sum(_, _): 200
    place

def returned(node: Term, store: Term.Store[Local]) -> i64:
    return match node in store:
        Term.Number(value): value + 2
        _: 9

def main() -> i32:
    region terms(4096):
        store: Term.Store[Local] = Term.Store(terms)
        in store:
            number: Term = Term.Number(5)
            sum: Term = Term.Sum(number, number)
            return 1 if typed(number, store) != 5 or typed(sum, store) != 100
            return 2 if untyped(number, store) != 6 or untyped(sum, store) != 200
            return 3 if returned(number, store) != 7 or returned(sum, store) != 9
            return 0
PROGRAM
echo "matched values smoke OK: a match over columns and over a node in a store gives a value"
