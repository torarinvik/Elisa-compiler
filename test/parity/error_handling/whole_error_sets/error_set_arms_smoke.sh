#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `error First:` in a `catch`, or in a `match` over the error it caught, takes every error of the
# set `First`. It used to bind a new name `First` and to take every error of every set, and the arms
# after it were never reached. The arm mixes with arms for single errors and with `First name:`. An
# arm that can take nothing any more, a set that the call cannot raise and a set without an arm are
# refused, whichever of the two forms the arms have.
#
# Usage: test/parity/error_handling/whole_error_sets/error_set_arms_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/error-set-arms.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "error set arms smoke FAIL: $*" >&2; exit 1; }

# The sets and the function that every program below catches; the body of `kind` follows.
cat > "$work/sets" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error First:
    One

error Second:
    Two(code: i64)
    Three

error Other:
    Four

def fails(which: i64) -> i64 error[First, Second]:
    raise First.One if which == 1
    raise Second.Two(7) if which == 2
    raise Second.Three if which == 3
    0

def main() -> i32:
    kind(0) * 64 + kind(1) * 16 + kind(2) * 4 + kind(3)

def kind(which: i64) -> i32:
EOF
# program NAME: writes a program whose `kind` has the lines of the standard input.
program() { { cat "$work/sets"; sed 's/^/    /'; } > "$work/$1.elisa"; }
runs() {
    local level status
    for level in -O0 -O2; do
        "$ELISAC" "$level" -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/log" 2>&1 || fail "$1 at $level: $(grep -v warning: "$work/log" | head -3)"
        cc $ELISA_LINK_EXE_FLAGS "$work/$1.o" "$RUNTIME" -o "$work/$1" -lm -lpthread 2> "$work/log" || fail "$1 does not link: $(head -3 "$work/log")"
        status=0; "$work/$1" || status=$?
        [ "$status" = "$2" ] || fail "$1 at $level gives $status instead of $2"
    done
}
# refused NAME LINE TEXT: refused once, at the line that holds LINE, with TEXT in the message.
refused() {
    local expected line
    if "$ELISAC" -emit check "$work/$1.elisa" > "$work/log" 2>&1; then fail "$1 is accepted"; fi
    expected=$(grep -nF -- "$2" "$work/$1.elisa" | tail -1 | cut -d: -f1)
    line=$(grep -v warning: "$work/log" | grep -F -- "$3" | sed 's/^[^:]*:\([0-9]*\).*/\1/')
    [ "$line" = "$expected" ] || fail "$1: expected \`$3\` at line $expected, got: $(cat "$work/log")"
    [ "$(grep -v warning: "$work/log" | grep -c "$1.elisa:")" = 1 ] || fail "$1 is refused more than once: $(cat "$work/log")"
}

program whole <<'EOF'
catch fails(which):
    _: 0
    error First: 1
    error Second: 2
EOF
runs whole 26
program mixed <<'EOF'
catch fails(which):
    _: 0
    Second.Two(code): code.i32() - 4
    error First: 1
    Second rest: 2 if rest is Second.Three else 9
EOF
runs mixed 30
program value <<'EOF'
result: i32 = catch fails(which):
    _: 0
    error First: 1
    Second.Two(_): 3
    error rest: 2
result
EOF
runs value 30
program matched <<'EOF'
catch fails(which):
    _: 0
    error fault:
        match fault:
            error First: 1
            error Second: 2
EOF
runs matched 26
# A name that is no error set takes whatever is left, as before.
program named <<'EOF'
catch fails(which):
    _: 0
    error first: 3
EOF
runs named 63

cat > "$work/modules.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

module Faults:
    public:
        error First:
            One

        error Second:
            Two

        def fails(which: i64) -> i64 error[First, Second]:
            raise First.One if which == 1
            raise Second.Two if which == 2
            0

        def inside(which: i64) -> i32:
            catch fails(which):
                _: 0
                error First: 1
                error Second: 2

module Imports:
    from Faults import First, Second, fails
    public:
        def inside(which: i64) -> i32:
            catch fails(which):
                _: 0
                error First: 1
                error Second: 2

def outside(which: i64) -> i32:
    catch Faults::fails(which):
        _: 0
        error Faults::First: 1
        error Faults::Second: 2

def main() -> i32:
    total: i32 = Faults::inside(1) + Imports::inside(1) + outside(1)
    total * 10 + Faults::inside(2) + Imports::inside(2) + outside(2)
EOF
runs modules 36

program missing <<'EOF'
catch fails(which):
    _: 0
    error First: 1
EOF
refused missing 'error First: 1' 'non-exhaustive catch over Second; missing Second.Three, Second.Two'
program late <<'EOF'
catch fails(which):
    _: 0
    error First: 1
    First.One: 3
    error Second: 2
EOF
refused late 'First.One: 3' 'arm "First.One" is unreachable'
program twice <<'EOF'
catch fails(which):
    _: 0
    error First: 1
    First again: 3
    error Second: 2
EOF
refused twice 'First again: 3' 'arm "First" is unreachable'
program covered <<'EOF'
catch fails(which):
    _: 0
    First.One: 1
    error First: 3
    error Second: 2
EOF
refused covered 'error First: 3' 'arm "First" is unreachable'
program after <<'EOF'
catch fails(which):
    _: 0
    error fault: 1
    error Second: 2
EOF
refused after 'error Second: 2' 'arm "Second" is unreachable'
for form in 'error Other' 'Other fault' 'error Nowhere::Other'; do
    program foreign <<EOF
catch fails(which):
    _: 0
    error First: 1
    error Second: 2
    $form: 3
EOF
    name=${form#error }; name=${name% fault}
    refused foreign "$form: 3" "catch arm \"$name\" does not match"
done
program foreign_match <<'EOF'
catch fails(which):
    _: 0
    error fault:
        match fault:
            error First: 1
            error Second: 2
            error Other: 3
EOF
refused foreign_match 'error Other: 3' 'catch arm "Other" does not match'

# The formatter keeps the form that an arm has.
"$ELISAC" -emit fmt -o "$work/mixed.fmt" "$work/mixed.elisa" > "$work/log" 2>&1 || fail "the formatter refused: $(head -1 "$work/log")"
grep -q '^        error First:$' "$work/mixed.fmt" && grep -q '^        Second rest:$' "$work/mixed.fmt" || fail "the formatter changed an arm for a set"

echo "error set arms smoke OK"
