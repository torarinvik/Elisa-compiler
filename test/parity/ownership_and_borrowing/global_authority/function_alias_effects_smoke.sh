#!/usr/bin/env bash
# An alias of a function type keeps what the type declares, wherever the alias stands. The effect
# `Global` was lost where the caller cannot name the alias: the field, the result or the element of
# a module's type was called without a grant. An alias of an alias was no function at all.
#
# Each form is called once with the grant and once without, and once with a type without the effect.
# A form with a linear parameter is called with the token given up and with it kept. Stage0 is asked
# the same where it is there; it has no generic alias of a function type, and it takes the value of a
# dictionary for an optional one.
#
# Usage: test/parity/ownership_and_borrowing/global_authority/function_alias_effects_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
work="$(mktemp -d "${TMPDIR:-/tmp}/function-alias.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failed=0

# Writes the program NAME for FORM: a function type FUNCTION behind an alias, called with the
# ARGUMENTS under the grant GRANT by a function with the further parameters MORE.
program() {
    local name="$1" form="$2" function="$3" arguments="$4" grant="$5" more="$6"
    local module="module Orders:
    public:
        type Planner = $function
        struct Order:
            plan: Planner
            plans: darray[Planner]
            named: dict[i64, Planner]
        def made(order: Order&) -> Planner:
            order.plan"
    local declared="$module" parameter='order: Orders::Order&' callee='order.plan' before='' owner='asked'
    case "$form" in
        same_file) declared="type Planner = $function"; parameter='planner: Planner'; callee='planner' ;;
        same_file_field) declared="type Planner = $function
struct Order:
    plan: Planner"; parameter='order: Order&' ;;
        two_aliases) declared="type First = $function
type Planner = First"; parameter='planner: Planner'; callee='planner' ;;
        two_modules) declared="module Kinds:
    public:
        type First = $function
module Orders:
    public:
        type Planner = Kinds::First
        struct Order:
            plan: Planner" ;;
        generic) declared="type Planner[V] = $function"; parameter='planner: Planner[i64]'; callee='planner' ;;
        parameter) parameter='planner: Orders::Planner'; callee='planner' ;;
        field) ;;
        local) before='    chosen = order.plan
'; callee='chosen' ;;
        result) callee='Orders::made(order)' ;;
        element) callee='order.plans[0]' ;;
        value) callee='order.named[1]' ;;
        protocol) declared="module Plans:
    public:
        type Planner = $function
protocol Planning:
    def planned(self: Self&) -> Plans::Planner
struct Order:
    plan: Plans::Planner
impl Planning for Order:
    def planned(self: Order&) -> Plans::Planner:
        self.plan"; parameter='order: V&'; callee='order.planned()'; owner='asked[V: Planning]' ;;
    esac
    printf 'linear struct Token:\n    value: i64\n%s\ndef %s(%s%s) -> i64 can[Abort.Panic]:\n%s    %s(%s)%s\n' \
        "$declared" "$owner" "$parameter" "$more" "$before" "$callee" "$arguments" "$grant" > "$work/$name.elisa"
}

# Whether COMPILER, with the FORM of output that only analyses, takes the program NAME.
takes() { ELISA_DIAGNOSTIC_STYLE=plain "$1" -emit "$2" "$work/$3.elisa" > "$work/$3.$2" 2>&1; }

# Holds both compilers to the program NAME: `accepted`, or refused with WORDS.
judge() {
    local name="$1" form="$2" words="$3" compiler output
    for compiler in "$ELISAC check" "$STAGE0 semantic"; do
        output="${compiler##* }"
        compiler="${compiler% *}"
        [[ "$output" == check || ( -x "$compiler" && "$form" != generic && "$form" != value ) ]] || continue
        if [[ "$output" == semantic ]]; then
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
        printf 'function alias effects smoke FAIL: %s with -emit %s: %s expected\n' "$name" "$output" "$words" >&2
        grep -v 'warning:' "$work/$name.$output" | sed 's|.*/||' | head -3 >&2 || true
    done
}

for form in same_file same_file_field two_aliases two_modules generic parameter field local result element value protocol; do
    program "${form}_granted" "$form" 'fn(i64) -> i64 can[Global{Read,Write}]' 1 ' can Global{Read,Write}' ''
    judge "${form}_granted" "$form" accepted
    program "${form}_refused" "$form" 'fn(i64) -> i64 can[Global{Read,Write}]' 1 '' ''
    judge "${form}_refused" "$form" 'requires can[Global]'
    program "${form}_plain" "$form" 'fn(i64) -> i64' 1 '' ''
    judge "${form}_plain" "$form" accepted
    program "${form}_given_up" "$form" 'fn(Token) -> i64' 'move token' '' ', token: Token'
    judge "${form}_given_up" "$form" accepted
    program "${form}_kept" "$form" 'fn(Token) -> i64' token '' ', token: Token'
    judge "${form}_kept" "$form" 'linear value "token" must be'
done
[[ "$failed" == 0 ]] || exit 1
echo 'function alias effects smoke OK'
