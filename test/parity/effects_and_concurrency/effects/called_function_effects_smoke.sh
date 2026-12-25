#!/usr/bin/env bash
# The effects that a function value needs are those of the functions its body runs, chosen by what
# each call gives first, and not those of every function that has the name. Stage1 counted
# `__cast__(cstr?) -> sview` for each `.sview()`, and `pop(Other)` for the `pop` of a list, so a
# program was refused for a function that it never runs.
#
# Each form of a call is asked twice: where only the function for another type needs `Unsafe`,
# which is accepted, and where the one that runs needs it, which is refused.
#
# Usage: test/parity/effects_and_concurrency/effects/called_function_effects_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/called-function.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failed=0

types='struct Mine:
    number: i64
struct Other:
    number: i64
struct Holder:
    text: view[u8]
struct Acting:
    act: fn(i64) -> i64 can[Abort.Panic]'

unsafe='    can Unsafe.PointerCast:
        return'

# Holds the program NAME, the types above, DECLARATIONS and a function that takes a GIVEN type and
# whose body is USE, to WANTED: `accepted` or `refused`, where that function is handed to a place
# that names no `Unsafe`.
judge() {
    local name="$1" wanted="$2" given="$3" declarations="$4" use="$5" taken=yes
    printf '%s\n%s\ndef called(given: %s, action: fn(%s) -> i64 can[Abort.Panic]) -> i64 can[Abort.Panic]:\n    action(given)\ndef used(given: %s) -> i64 can[Abort.Panic]:\n    %s\ndef site(given: %s) -> i64 can[Abort.Panic]:\n    called(given, used)\n' \
        "$types" "$declarations" "$given" "$given" "$given" "$use" "$given" > "$work/$name.elisa"
    ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/$name.elisa" > "$work/$name.txt" 2>&1 || taken=no
    if [[ "$wanted" == accepted && "$taken" == no ]]; then
        echo "FAIL $name: refused"
    elif [[ "$wanted" == refused ]] && ! grep -Eq "argument 2 to \"called\" expects .* got .*Unsafe" "$work/$name.txt"; then
        echo "FAIL $name: not refused for its effects"
    else
        return 0
    fi
    grep -v 'warning:' "$work/$name.txt" | head -5
    failed=1
}

# What RECEIVER, the type of the first parameter, needs `Unsafe` for: `measure`, a conversion to a
# number, a sum and a comparison, whose RESULT is safe or not.
measure() { printf 'def measure(value: %s) -> i64:\n%s %s\n' "$1" "$2" "$3"; }
converted() { printf 'def __cast__(value: %s) -> i64:\n%s %s\n' "$1" "$2" "$3"; }
safe='   '

# A method and a bare call, on structs and on views, which are told apart by their elements.
judge method_of_other accepted Mine "$(measure Other "$unsafe" value.number)
$(measure Mine "$safe" value.number)" 'given.measure()'
judge method refused Mine "$(measure Other "$safe" value.number)
$(measure Mine "$unsafe" value.number)" 'given.measure()'
judge call_of_other accepted Mine "$(measure Other "$unsafe" value.number)
$(measure Mine "$safe" value.number)" 'measure(given)'
judge call refused Mine "$(measure Other "$safe" value.number)
$(measure Mine "$unsafe" value.number)" 'measure(given)'
for form in 'given.measure()' 'measure(given)'; do
    judge view_of_other accepted 'view[u8]' "$(measure 'view[i64]' "$unsafe" 'value.len.i64()')
$(measure 'view[u8]' "$safe" 'value.len.i64()')" "$form"
    judge view_call refused 'view[u8]' "$(measure 'view[i64]' "$safe" 'value.len.i64()')
$(measure 'view[u8]' "$unsafe" 'value.len.i64()')" "$form"
done

# A conversion: for a view and for a struct's field, where the program declares one from a C string.
from_text="def __cast__(value: cstr?) -> sview:
$unsafe value[:] if value != null else \"\""
judge conversion_of_other accepted 'view[u8]' "$from_text" 'given.sview().len.i64()'
judge field_conversion_of_other accepted Holder "$from_text" 'given.text.sview().len.i64()'
judge number_of_other accepted Mine "$(converted Other "$unsafe" value.number)
$(converted Mine "$safe" value.number)" 'given.i64()'
judge conversion refused Mine "$(converted Other "$safe" value.number)
$(converted Mine "$unsafe" value.number)" 'given.i64()'
judge view_conversion refused 'view[u8]' "$(converted 'view[u8]' "$unsafe" 'value.len.i64()')" 'given.i64()'

# A method that the type has itself, and a function that a struct holds, beside a function of the name.
judge own_method accepted 'mutable darray[i64]&' "def pop(value: Other) -> i64:
$unsafe value.number" 'given.pop()'
judge own_view_method accepted 'view[u8]' "def sview(value: Other) -> i64:
$unsafe value.number" 'given.sview().len.i64()'
judge held_function accepted Acting "def act(value: Other, number: i64) -> i64:
$unsafe value.number + number" 'given.act(1)'

# An operator, whose operand names its type.
judge operator refused Mine "def __add__(self: Mine, other: Mine) -> Mine:
$unsafe Mine{number: self.number + other.number}" 'sum: Mine = given + given
    sum.number'
judge comparison refused Mine "def __eq__(self: Mine, other: Mine) -> bool:
$unsafe self.number == other.number" '1 if given == given else 0'
judge operator_of_other accepted Mine "def __add__(self: Other, other: Other) -> Other:
$unsafe Other{number: self.number + other.number}
def __add__(self: Mine, other: Mine) -> Mine:
    Mine{number: self.number + other.number}" 'sum: Mine = given + given
    sum.number'

# A type parameter, a number, and an effect that comes through a function between.
judge generic refused Mine "def kept[T](value: T) -> i64:
$unsafe 1" 'given.kept()'
judge number refused i64 "def twice(value: i64) -> i64:
$unsafe value * 2" 'given.twice()'
judge between refused Mine "$(measure Mine "$unsafe" value.number)
def through(value: Mine) -> i64:
    value.measure()" 'given.through()'
judge between_own accepted 'view[u8]' "$from_text
def through(value: view[u8]) -> i64:
    value.sview().len.i64()" 'given.through()'

# The same inside a function literal.
judge_literal() {
    judge "$1" "$2" "$3" "$4
def handed(given: $3) -> i64 can[Abort.Panic]:
    called(given, fn(value) => $5)" 0
}
judge_literal literal_of_other accepted Mine "$(measure Other "$unsafe" value.number)
$(measure Mine "$safe" value.number)" 'value.measure()'
judge_literal literal_conversion_of_other accepted 'view[u8]' "$from_text" 'value.sview().len.i64()'
judge_literal literal refused Mine "$(measure Other "$safe" value.number)
$(measure Mine "$unsafe" value.number)" 'value.measure()'

# A function given to a method: a protocol's, or one that a field holds under the same name.
visitor='permission Speech:
    Loud
protocol Visitor:
    def visit(self: Self, action: fn(i64) -> i64) -> i64
impl Visitor for Mine:
    def visit(self: Mine, action: fn(i64) -> i64) -> i64:
        action(self.number)
struct Visited:
    visit: fn(fn(i64) -> i64 can[Speech.Loud]) -> i64
def speaking(value: i64) -> i64 can[Speech.Loud]:
    value'
judge_visit() {
    local name="$1" wanted="$2" body="$3"
    printf '%s\n%s\n%s\n' "$types" "$visitor" "$body" > "$work/$name.elisa"
    ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/$name.elisa" > "$work/$name.txt" 2>&1 || true
    if grep -Eq 'argument 2 to "visit" expects .* got .*Speech' "$work/$name.txt"; then
        [[ "$wanted" == accepted ]] || return 0
        echo "FAIL $name: refused"
    else
        [[ "$wanted" == refused ]] || return 0
        echo "FAIL $name: not refused"
    fi
    grep -v 'warning:' "$work/$name.txt" | head -5
    failed=1
}
judge_visit field_of_the_name accepted 'def site(own: Visited&) -> i64:
    own.visit(speaking)'
judge_visit field_of_an_element accepted 'def site(all: darray[Visited]&) -> i64:
    all[0].visit(speaking)'
judge_visit protocol_method refused 'def site(own: Mine&) -> i64:
    own.visit(speaking)'

# An implementation may need no effect that its protocol does not state.
judge_measured() {
    printf '%s\n%s\nprotocol Measured:\n    def size(self: Self) -> i64\nimpl Measured for Holder:\n    def size(self: Holder) -> i64:\n        self.%s\n' "$types" "$3" "$4" > "$work/$1.elisa"
    ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/$1.elisa" > "$work/$1.txt" 2>&1 || true
    if grep -Fq 'not granted by the protocol' "$work/$1.txt"; then
        [[ "$2" == accepted ]] || return 0
        echo "FAIL $1: refused"
    else
        [[ "$2" == refused ]] || return 0
        echo "FAIL $1: not refused"
    fi
    grep -v 'warning:' "$work/$1.txt" | head -5
    failed=1
}
judge_measured implementation_of_other accepted "$from_text" 'text.sview().len.i64()'
judge_measured implementation refused "$(converted 'view[u8]' "$unsafe" 'value.len.i64()')" 'text.i64()'

[[ "$failed" == 0 ]] || exit 1
echo 'called function effects smoke OK'
