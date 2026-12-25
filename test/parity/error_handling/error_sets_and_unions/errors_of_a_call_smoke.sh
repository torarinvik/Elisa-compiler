#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The errors that a `match`, an `is`, a `catch` or a `try` counts with are those of the function that
# the call runs: with its type written out, a method whose name some struct also has as a field, or
# an operation of an effect beside a function of its name. An error left out in one of these forms
# once passed without a word, and the program went on with a value that nobody had set. So did one of
# an error set that `error[..]` names by some of its variants, by another name or by a parameter.
#
# Both compilers run the first five programs at -O0 and -O2 and refuse each of the others but
# arms_by_alias, which Stage1 alone runs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
source "$ROOT/test/parity/shared/stage0_programs.sh"
FIXTURES="$ROOT/test/repro/error_handling/errors_of_a_call"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/errors-of-a-call.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "errors of a call smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link with"

for program in followed_calls fitted_arguments beside_a_raising_module named_error_sets named_by_alias arms_by_alias; do
    compilers=("$ELISACORE_BIN" "$STAGE1")
    # Stage0 compares an arm with the path of the error set as they are written.
    [[ "$program" == arms_by_alias ]] && compilers=("$STAGE1")
    for compiler in "${compilers[@]}"; do
        link_flags="$ELISA_LINK_EXE_FLAGS"
        [[ "$compiler" == "$STAGE1" ]] || link_flags+=" $ELISA_STAGE0_ARCHIVE_FLAGS"
        for level in -O0 -O2; do
            "$compiler" -emit obj "$level" -o "$WORK/program.o" "$FIXTURES/$program.elisa" > "$WORK/log" 2>&1 ||
                fail "$compiler $level refused $program: $(grep -v warning "$WORK/log" | head -3)"
            "$CLANG" $link_flags -o "$WORK/program" "$WORK/program.o" "$RUNTIME" ||
                fail "$compiler $level: $program does not link"
            status=0
            "$WORK/program" || status=$?
            [[ "$status" == 0 ]] || fail "$compiler $level: $program ends with $status"
        done
    done
done

DECLARED="$(cat <<'PROGRAM'
error Trouble:
    Bad
    Worse

error Failure:
    Lost

enum Verdict:
    Onward
    Ended

effect Observation:
    def judged(number: i64) -> Verdict error[Trouble]

struct Holder:
    number: i64

struct Report:
    checked: bool

def judged(number: i64) -> Verdict error[Failure]:
    raise Failure.Lost if number > 3
    Verdict.Onward

def tried[Item](item: Item, number: i64) -> Verdict error[Trouble]:
    raise Trouble.Worse if number > 3
    Verdict.Onward

def checked(self: Holder) -> Verdict error[Trouble]:
    raise Trouble.Worse if self.number > 3
    Verdict.Onward

def rank(verdict: Verdict) -> i64:
    match verdict:
        Verdict.Onward: 1
        Verdict.Ended: 2
PROGRAM
)"
count=0
refused() { # refused NAME, what stage1 says; the function on standard input
    { printf '%s\n\n' "$DECLARED"; cat; } > "$WORK/$1.elisa"
    if "$ELISACORE_BIN" -emit semantic "$WORK/$1.elisa" > "$WORK/log" 2>&1; then
        fail "stage0 took $1"
    fi
    if "$STAGE1" -emit check "$WORK/$1.elisa" > "$WORK/log" 2>&1; then
        fail "$1 passed without a word"
    fi
    grep -qF -- "$2" "$WORK/log" || fail "$1 was refused with other words: $(grep -v warning "$WORK/log" | head -3)"
    count=$((count + 1))
}

for form in written_type method operation; do
    case "$form" in
        written_type) name=tried; call='tried[i64](1, held.number)' ;;
        method) name=checked; call='held.checked()' ;;
        operation) name=judged; call='Observation.judged(held.number)' ;;
    esac
    can=""
    [[ "$form" == operation ]] && can=" can[Observation]"
    refused "${form}_catch_value" 'non-exhaustive catch over Trouble; missing Trouble.Worse' <<PROGRAM
def pick(held: Holder) -> i64$can:
    result: i64 = catch $call:
        verdict: rank(verdict)
        Trouble.Bad: 7
    result
PROGRAM
    refused "${form}_catch_other_error" 'Failure.Lost' <<PROGRAM
def pick(held: Holder) -> i64$can:
    result: i64 = catch $call:
        verdict: rank(verdict)
        Failure.Lost: 8
    result
PROGRAM
    refused "${form}_catch_statement" 'non-exhaustive catch over Trouble; missing Trouble.Worse' <<PROGRAM
def keep(place: mutable i64&, value: i64) -> void:
    place <- value

def pick(held: Holder) -> i64$can:
    result: mutable i64 = 0
    catch $call:
        verdict: keep(&result, rank(verdict))
        Trouble.Bad: keep(&result, 7)
    result
PROGRAM
    refused "${form}_match" "\"$name\" may raise Trouble, for which a \`match\` has no arm" <<PROGRAM
def pick(held: Holder) -> i64$can:
    match $call:
        Verdict.Onward: 1
        Verdict.Ended: 2
PROGRAM
    refused "${form}_is" "\"$name\" may raise Trouble, which \`is\` cannot test for" <<PROGRAM
def pick(held: Holder) -> i64$can:
    return 1 if $call is Verdict.Onward
    2
PROGRAM
    refused "${form}_try_undeclared" 'try without else requires the current function to return an error union' <<PROGRAM
def pick(held: Holder) -> i64$can:
    verdict: Verdict = try $call
    rank(verdict)
PROGRAM
    refused "${form}_try_other_error" 'cannot propagate Trouble.Bad from a function returning Failure.Lost' <<PROGRAM
def pick(held: Holder) -> i64 error[Failure]$can:
    verdict: Verdict = try $call
    rank(verdict)
PROGRAM
    refused "${form}_try_one_variant" 'cannot propagate Trouble.Worse from a function returning Trouble.Bad' <<PROGRAM
def pick(held: Holder) -> i64 error[Trouble.Bad]$can:
    verdict: Verdict = try $call
    rank(verdict)
PROGRAM
done

# The error set may be named otherwise than by its own name, or by some of its variants.
while IFS='|' read -r form errors call; do
    refused "$form" 'missing Trouble.Worse' <<PROGRAM
type Mishap = Trouble

def read(number: i64) -> i64 error[$errors]:
    raise Trouble.Worse if number > 3
    number

def bridged[errorset Errors](callback: fn(i64) -> i64 error[Errors], number: i64) -> i64 error[Errors]:
    try callback(number)

def pick(number: i64) -> i64:
    result: i64 = catch $call:
        value: value
        Trouble.Bad: 7
    result
PROGRAM
done <<'FORMS'
variants|Bad, Worse|read(number)
other_name|Mishap|read(number)
parameter|Trouble|bridged(read, number)
parameter_of_another_name|Mishap|bridged(read, number)
FORMS

# A function type names its error set with the whole path, whatever other set has the last name.
refused function_type 'missing Trouble.Worse' <<'PROGRAM'
module Near:
    public:
        error Trouble:
            Bad
            Worse

module Far:
    public:
        error Trouble:
            Odd

def read(number: i64) -> i64 error[Near::Trouble]:
    raise Near::Trouble.Worse if number > 3
    number

def pick(number: i64) -> i64:
    held: fn(i64) -> i64 error[Near::Trouble] = read
    result: i64 = catch held(number):
        value: value
        Near::Trouble.Bad: 7
    result
PROGRAM

echo "errors of a call smoke OK: 5 programs by both compilers and one by stage1 at -O0 and -O2, $count refused"
