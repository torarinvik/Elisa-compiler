#!/usr/bin/env bash
# A function given for a place of a function type fits it only where it needs no effect that the
# type does not name, raises no error that it does not name, and writes through no reference that
# the type only lends for reading. Stage1 compared nothing but effects, and those at a few places:
# a function that changed what its caller had lent was built and run.
#
# Each place takes a function that fits and refuses three that do not; one place judges every kind;
# and a function value is judged like the function it was made from. A call of a function value that
# may fail has to handle the failure. Stage0 is asked the same, but for what is marked `stage1`:
# a failure behind `get`, which it does not have, and a function that needs fewer effects than
# a default, a list or a field names, which it refuses although nothing can go wrong.
#
# Usage: test/parity/effects_and_concurrency/effects/function_values_fit_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
work="$(mktemp -d "${TMPDIR:-/tmp}/function-values.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failed=0

declarations='linear struct Token:
    value: i64
error Trouble:
    Always
error Other:
    Once
permission Speech:
    Loud
type Positive = i64 where value > 0
alias Both = Memory.Allocate, Abort.Panic
def plain(value: i64) -> i64:
    value
def allocating(value: i64) -> i64 can[Memory.Allocate]:
    value
def stopping(value: i64) -> i64 can[Abort.Panic]:
    value
def speaking(value: i64) -> i64 can[Speech.Loud]:
    value
def both(value: i64) -> i64 can[Both]:
    value
def failing(value: i64) -> i64 error[Trouble]:
    raise Trouble.Always if value > 2
    value
def failing_twice(value: i64) -> i64 error[Trouble, Other]:
    raise Trouble.Always if value > 2
    raise Other.Once if value > 1
    value
def silent(value: i64) -> void:
    pass
def reading(value: i64&) -> i64:
    1
def changing(value: mutable i64&) -> i64:
    value <- 9
    1
def keeping(value: Token&) -> i64:
    1
def positive(value: Positive) -> i64:
    value'

# Whether COMPILER, with the FORM of output that only analyses, takes the program NAME.
takes() { ELISA_DIAGNOSTIC_STYLE=plain "$1" -emit "$2" "$work/$3.elisa" > "$work/$3.$2" 2>&1; }

# Holds the COMPILERS, `both` or `stage1`, to the program NAME, the declarations above and BODY:
# `accepted`, or refused with WORDS.
judge() {
    local compilers="$1" name="$2" body="$3" words="$4" compiler output taken
    printf '%s\n%s\n' "$declarations" "$body" > "$work/$name.elisa"
    for compiler in "$ELISAC check" "$STAGE0 semantic"; do
        output="${compiler##* }"
        compiler="${compiler% *}"
        if [[ "$output" == semantic ]]; then
            [[ "$compilers" == both && -x "$compiler" ]] || continue
            (cd "$(dirname "$compiler")/.." && takes "$compiler" "$output" "$name") && taken=yes || taken=no
        else
            takes "$compiler" "$output" "$name" && taken=yes || taken=no
        fi
        if [[ "$words" == accepted ]]; then
            [[ "$taken" == yes ]] && continue
        elif [[ "$taken" == no ]] && grep -v 'warning:' "$work/$name.$output" | grep -Fq "$words"; then
            continue
        fi
        failed=$((failed + 1))
        printf 'function values fit smoke FAIL: %s with -emit %s: %s expected\n' "$name" "$output" "$words" >&2
        grep -v 'warning:' "$work/$name.$output" | sed 's|.*/||' | head -3 >&2 || true
    done
}

# A program that gives the function GIVEN for PLACE, whose type is WANTED.
placed() {
    local place="$1" given="$2" wanted="$3"
    local taken="def taken(action: $wanted) -> i64:
    0" holder="struct Holder:
    plan: mutable $wanted"
    case "$place" in
        argument) printf '%s\ndef site() -> i64:\n    taken(%s)' "$taken" "$given" ;;
        named) printf '%s\ndef site() -> i64:\n    taken(action: %s)' "$taken" "$given" ;;
        default) printf 'def taken(action: %s = %s) -> i64:\n    0' "$wanted" "$given" ;;
        local) printf 'def site() -> i64:\n    action: %s = %s\n    0' "$wanted" "$given" ;;
        assigned) printf 'def site(first: %s) -> i64:\n    action: mutable %s = first\n    action <- %s\n    0' "$wanted" "$wanted" "$given" ;;
        literal) printf '%s\ndef site() -> i64:\n    held: Holder = Holder{plan: %s}\n    0' "$holder" "$given" ;;
        field) printf '%s\ndef site(held: mutable Holder&) -> void:\n    held.plan <- %s' "$holder" "$given" ;;
        returned) printf 'def site() -> (%s):\n    return %s' "$wanted" "$given" ;;
        implicit) printf 'def site() -> (%s):\n    %s' "$wanted" "$given" ;;
        list) printf 'def site() -> i64 can[Memory.Allocate]:\n    plans: darray[%s] = [%s]\n    0' "$wanted" "$given" ;;
        pushed) printf 'def site(plans: mutable darray[%s]&) -> void can[Memory.Allocate]:\n    plans.push(%s)' "$wanted" "$given" ;;
        element) printf 'def site(plans: mutable darray[%s]&) -> void can[Abort.Panic]:\n    plans[0] <- %s' "$wanted" "$given" ;;
        alias) printf 'type Plan = %s\ndef taken(action: Plan) -> i64:\n    0\ndef site() -> i64:\n    taken(%s)' "$wanted" "$given" ;;
        module) printf 'module Taking:\n    public:\n        def taken(action: %s) -> i64:\n            0\ndef site() -> i64:\n    Taking::taken(%s)' "$wanted" "$given" ;;
        generic) printf 'def taken[T](action: %s, more: T) -> i64:\n    0\ndef site() -> i64:\n    taken(%s, 1)' "$wanted" "$given" ;;
        method) printf 'struct Order:\n    value: i64\ndef taking(self: Order&, action: %s) -> i64:\n    0\ndef site(order: Order&) -> i64:\n    order.taking(%s)' "$wanted" "$given" ;;
        protocol) printf 'struct Order:\n    value: i64\nprotocol Taking:\n    def taking(self: Self&, action: %s) -> i64\nimpl Taking for Order:\n    def taking(self: Order&, action: %s) -> i64:\n        0\ndef site[V: Taking](order: V&) -> i64:\n    order.taking(%s)\ndef used(order: Order&) -> i64:\n    site(order)' "$wanted" "$wanted" "$given" ;;
    esac
}

for place in argument named default local assigned literal field returned implicit list pushed element alias module generic method protocol; do
    judge both "${place}_fits" "$(placed "$place" allocating 'fn(i64) -> i64 can[Memory.Allocate]')" accepted
    judge both "${place}_reads" "$(placed "$place" reading 'fn(mutable i64&) -> i64')" accepted
    judge both "${place}_effect" "$(placed "$place" allocating 'fn(i64) -> i64')" 'fn(i64) -> i64 can[Memory]'
    judge both "${place}_error" "$(placed "$place" failing 'fn(i64) -> i64')" 'fn(i64) -> i64 | Trouble'
    judge both "${place}_mutable" "$(placed "$place" changing 'fn(i64&) -> i64')" 'fn(mutable i64&) -> i64'
done

# Every kind, at one place.
while IFS='|' read -r compilers name given wanted words; do
    judge "$compilers" "kind_$name" "$(placed argument "$given" "$wanted")" "$words"
done <<'KINDS'
both|fewer_effects|plain|fn(i64) -> i64 can[Memory.Allocate]|accepted
both|effect_group|allocating|fn(i64) -> i64 can[Memory]|accepted
both|effect_alias|both|fn(i64) -> i64 can[Memory.Allocate, Abort.Panic]|accepted
both|effect_alias_named|allocating|fn(i64) -> i64 can[Both]|accepted
both|effect_alias_more|both|fn(i64) -> i64 can[Memory.Allocate]|expects fn(i64) -> i64 can[Memory], got
both|abort|stopping|fn(i64) -> i64|got fn(i64) -> i64 can[Abort]
both|own_effect|speaking|fn(i64) -> i64|got fn(i64) -> i64 can[Speech]
both|own_effect_named|speaking|fn(i64) -> i64 can[Speech]|accepted
both|no_error|plain|fn(i64) -> i64 error[Trouble]|accepted
both|same_error|failing|fn(i64) -> i64 error[Trouble]|accepted
both|other_error|failing|fn(i64) -> i64 error[Other]|expects fn(i64) -> i64 | Other, got fn(i64) -> i64 | Trouble
both|more_errors|failing_twice|fn(i64) -> i64 error[Trouble]|expects fn(i64) -> i64 | Trouble, got
both|no_result|silent|fn(i64) -> i64|got fn(i64) -> void
both|unwanted_result|plain|fn(i64) -> void|expects fn(i64) -> void, got
both|linear_by_reference|keeping|fn(Token) -> i64|expects fn(Token) -> i64, got fn(Token&) -> i64
both|refined|positive|fn(i64) -> i64|accepted
KINDS
judge stage1 fewer_effects_default "$(placed default plain 'fn(i64) -> i64 can[Memory.Allocate]')" accepted
judge stage1 fewer_effects_list "$(placed list plain 'fn(i64) -> i64 can[Memory.Allocate]')" accepted

# A permission that a body takes for itself with `can` is one its caller has to know of, wherever the
# function is then given a place; `trusted` keeps it in the body.
locally() {
    local inside="$1" nesting="$2"
    printf 'global mutable counted: i64 = 0\ndef granting(value: i64) -> i64:\n%s\n    value\n' "$inside"
    printf 'struct Holder:\n    value: i64\n    plan: fn(i64) -> i64\ndef taken(action: fn(i64) -> i64) -> i64:\n    0\n'
    case "$nesting" in
        literal) printf 'def site() -> i64:\n    held: Holder = Holder{value: 1, plan: granting}\n    0' ;;
        block) printf 'def site() -> i64:\n    held: Holder =\n        value: i64 = 1\n        Holder{value: value, plan: granting}\n    0' ;;
        block_call) printf 'def site() -> i64:\n    got: i64 =\n        value: i64 = taken(granting)\n        value\n    got' ;;
        arm) printf 'def site(which: i64) -> i64:\n    match which:\n        1: taken(granting)\n        _: 0' ;;
        branch) printf 'def site(which: bool) -> i64:\n    got: i64 = taken(granting) if which else 0\n    got' ;;
        loop) printf 'def site() -> i64:\n    for place in 0..<3 |total: i64 = 0| -> total:\n        total <- total + taken(granting)' ;;
        returned) printf 'def site() -> i64:\n    return 1 if taken(granting) == 0\n    0' ;;
    esac
}
for nesting in literal block block_call arm branch loop returned; do
    while IFS='|' read -r permission inside; do
        judge both "local_${permission}_$nesting" "$(locally "$(printf '%b' "$inside")" "$nesting")" "got fn(i64) -> i64 can[$permission]"
    done <<'PERMISSIONS'
Unsafe|    can Unsafe.PointerCast:\n        pass
Memory|    can Memory.Allocate:\n        pass
Abort|    can Abort.Panic:\n        pass
Global|    can Global{Read,Write}:\n        counted <- 1
Speech|    can Speech.Loud:\n        pass
PERMISSIONS
    judge both "local_trusted_$nesting" "$(locally "    trusted Unsafe.PointerCast:
        pass" "$nesting")" accepted
done

# The same with the cast of an unsafe pointer, in a function that a block puts into its struct.
judge both local_callback 'struct Calls:
    context: mutable void&?
    call: fn(mutable void&?) -> i64 can[Abort.Panic]
struct Kept:
    value: mutable i64
def called(context: mutable void&?) -> i64 can[Abort.Panic]:
    if context is place:
        held: mutable Kept& = place.cast[mutable Kept&] can Unsafe.PointerCast
        return held.value
    -1
def run(held: mutable Kept&) -> i64 can[Abort.Panic, Unsafe.PointerCast]:
    calls: Calls =
        context: mutable void&? = held.cast[mutable void&?] can Unsafe.PointerCast
        Calls{context: context, call: called}
    calls.call(calls.context)' 'can[Abort, Unsafe]'

# A function value handed on: a parameter, a local, a field, an element and what a call gives.
handed() {
    local value="$1" has="$2" wanted="$3"
    printf 'def taken(action: %s) -> i64:\n    0\n' "$wanted"
    case "$value" in
        parameter) printf 'def site(given: %s) -> i64:\n    taken(given)' "$has" ;;
        variable) printf 'def site(first: %s) -> i64:\n    given: %s = first\n    taken(given)' "$has" "$has" ;;
        field) printf 'struct From:\n    plan: %s\ndef site(given: From&) -> i64:\n    taken(given.plan)' "$has" ;;
        element) printf 'def site(given: darray[%s]&) -> i64 can[Abort.Panic]:\n    taken(given[0])' "$has" ;;
        result) printf 'def made(first: %s) -> (%s):\n    first\ndef site(first: %s) -> i64:\n    taken(made(first))' "$has" "$has" "$has" ;;
        alias) printf 'type Given = %s\ndef site(given: Given) -> i64:\n    taken(given)' "$has" ;;
    esac
}
for value in parameter variable field element result alias; do
    judge both "handed_${value}_fits" "$(handed "$value" 'fn(i64) -> i64 can[Memory.Allocate]' 'fn(i64) -> i64 can[Memory.Allocate, Abort.Panic]')" accepted
    judge both "handed_${value}_effect" "$(handed "$value" 'fn(i64) -> i64 can[Memory.Allocate]' 'fn(i64) -> i64')" 'got fn(i64) -> i64 can[Memory]'
    judge both "handed_${value}_error" "$(handed "$value" 'fn(i64) -> i64 error[Trouble]' 'fn(i64) -> i64')" 'got fn(i64) -> i64 | Trouble'
    judge both "handed_${value}_mutable" "$(handed "$value" 'fn(mutable i64&) -> i64' 'fn(i64&) -> i64')" 'got fn(mutable i64&) -> i64'
done

# The effect that is missing is named, with the row that would state it. `trusted` does not cover
# a global: the type has to name `Global`.
judge stage1 note_names_effect 'def counting(value: i64) -> i64 can[Abort.Panic, Global{Read,Write}]:
    counted <- counted + value
    counted
global mutable counted: i64 = 0
struct Holder:
    plan: fn(i64) -> i64 can[Abort.Panic]
def site() -> i64 can[Abort.Panic]:
    held: Holder = Holder{plan: counting}
    0' 'the function needs `Global`, which this type does not name; the type can state it as `can[Abort, Global]`'
judge both note_stated 'global mutable counted: i64 = 0
def counting(value: i64) -> i64 can[Abort.Panic, Global{Read,Write}]:
    can Global{Read,Write}:
        counted <- counted + value
        counted
struct Holder:
    plan: fn(i64) -> i64 can[Abort.Panic, Global{Read,Write}]
def site() -> i64 can[Abort.Panic]:
    held: Holder = Holder{plan: counting}
    0' accepted

# Calls of a function value that may fail, and of one that writes through its argument.
fallible='def site(action: fn(i64) -> i64 error[Trouble]) -> i64'
judge both call_returned "$fallible:
    action(1)" 'return type expects i64, got i64 | Trouble'
judge both call_bound "$fallible:
    got: i64 = action(1)
    got" 'variable "got" expects i64, got i64 | Trouble'
judge both call_argument "$fallible:
    plain(action(1))" 'argument 1 to "plain" expects i64, got i64 | Trouble'
judge both call_statement "$fallible:
    action(1)
    0" 'error union result must be handled'
judge both call_added "$fallible:
    action(1) + 1" ''
judge both call_field 'struct Holder:
    plan: fn(i64) -> i64 error[Trouble]
def site(held: Holder&) -> i64:
    held.plan(1)' 'return type expects i64, got i64 | Trouble'
judge both call_passed_on "$fallible error[Trouble]:
    action(1)" accepted
judge both call_tried "$fallible error[Trouble]:
    try action(1)" accepted
judge both call_caught "$fallible:
    catch action(1):
        value: value
        Trouble.Always: 0" accepted
judge stage1 call_got "$fallible:
    get action(1) else 0" accepted
judge both call_reading 'def site(action: fn(mutable i64&) -> i64, value: i64&) -> i64:
    action(value)' 'argument 1 to "action" expects mutable i64&, got i64&'
judge both call_reading_local 'def site(action: fn(mutable i64&) -> i64) -> i64:
    value: i64 = 1
    action(&value)' 'argument 1 to "action" expects mutable i64&, got stack i64&'
judge both call_writing 'def site(action: fn(mutable i64&) -> i64) -> i64:
    value: mutable i64 = 1
    action(&value)' accepted

# A failure may be kept where the type says so: a local, a parameter and what a handler returns.
judge both kept_local "$fallible:
    kept: i64 error[Trouble] = action(1)
    catch kept:
        value: value
        Trouble.Always: 0" accepted
judge both kept_argument "def taken(result: i64 error[Trouble]) -> i64:
    catch result:
        value: value
        Trouble.Always: 0
$fallible:
    taken(action(1)) + taken(failing(1))" accepted
judge both plain_kept_nowhere 'def site() -> i64 error[Trouble]:
    kept: i64 = failing(1)
    kept' 'variable "kept" expects i64, got i64 | Trouble'

# A function literal, whose parameters are of the types that its place names.
lending='def taken(action: fn(i64&) -> i64) -> i64:
    0
struct Wrapped:
    value: mutable i64
def taken_wrapped(action: fn(Wrapped&) -> i64) -> i64:
    0'
judge both literal_reads "$lending
def site() -> i64:
    taken(fn(value) => reading(value))" accepted
judge both literal_lent "$lending
def site() -> i64:
    taken(fn(value) => changing(value))" 'argument 1 to "changing" expects mutable i64&, got i64&'
judge both literal_writes "$lending
def site() -> void:
    action: fn(i64&) -> i64 = fn(value):
        value <- 9
        1" 'cannot assign through readonly ref "value"'
judge both literal_writes_field "$lending
def site() -> void:
    action: fn(Wrapped&) -> i64 = fn(value):
        value.value <- 9
        1" 'cannot mutate through readonly ref'
judge both literal_lends_field "$lending
def site() -> i64:
    taken_wrapped(fn(value) => changing(&value.value))" 'argument 1 to "changing" expects mutable i64&, got i64&'
judge both literal_fails 'def taken(action: fn(i64) -> i64) -> i64:
    0
def site() -> i64:
    taken(fn(value) => failing(value))' 'got fn(i64) -> i64 | Trouble'
judge both literal_writable 'def taken(action: fn(mutable i64&) -> i64) -> i64:
    0
def site() -> i64:
    taken(fn(value) => changing(value))' accepted
judge both literal_generic 'def taken[T](action: fn(T&) -> i64, value: T) -> i64:
    action(&value)
def site() -> i64:
    taken(fn(value) => changing(value), 1.i64())' 'argument 1 to "changing" expects mutable i64&, got T&'

# A parameter type that the call settles, a reference that may be absent, a view, and a failure
# without a value.
judge both generic_callee 'def taken[T](action: fn(T&) -> i64, value: T) -> i64:
    action(&value)
def site() -> i64:
    taken(changing, 1.i64())' 'got fn(mutable i64&) -> i64'
judge both optional_reference 'def wanted(value: mutable i64&?) -> i64:
    0
def taken(action: fn(i64&?) -> i64) -> i64:
    0
def site() -> i64:
    taken(wanted)' 'got fn(mutable i64&?) -> i64'
judge both writable_view 'def wanted(values: mutable view[i64]) -> i64:
    0
def taken(action: fn(view[i64]) -> i64) -> i64:
    0
def site() -> i64:
    taken(wanted)' 'expects fn(view[i64]) -> i64, got fn(mutable view[i64]) -> i64'
judge both failure_without_value 'def wanted(value: i64) -> void error[Trouble]:
    raise Trouble.Always if value > 2
def taken(action: fn(i64) -> void) -> i64:
    0
def site() -> i64:
    taken(wanted)' 'got fn(i64) -> void | Trouble'

[[ "$failed" == 0 ]] || exit 1
echo 'function values fit smoke OK'
