#!/usr/bin/env bash
# A field that shares its name with a function is still a field: handing it over hands over
# no function, whether its type can be named there or not. What a field's own function type
# declares counts, whatever the function of the same name does.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

# Reports a module Shop whose Order has a field `plan` of type $1 beside a function `plan`
# with the effects $2, and a caller outside with the body $3.
report() {
    out="$("$RPT" <<ELISA
module Shop:
    public:
        struct Number:
            value: i64
        type Planner = fn(i64) -> i64
        struct Order:
            plan: $1
        struct Asking:
            order: Order
        def plan(number: i64) -> i64$2:
            number
        def taken(number: Number) -> i64:
            number.value
        def applied(chosen: fn(i64) -> i64) -> i64:
            chosen(1)
def asked(order: Shop::Order&, asking: Shop::Asking&, place: usize) -> i64 can[Abort.Panic, Memory.Allocate]:
    $3
ELISA
)"
    grep -Fxq 'P 0' <<< "$out" || { printf 'did not parse:\n%s\n' "$out" >&2; exit 1; }
}
Effects=' can[Global{Read,Write}]'

accepted() {
    report "$1" "$Effects" "$2"
    ! grep -Fq 'can[Global]' <<< "$out" || { printf 'the field in %s taken for a function:\n%s\n' "$2" "$out" >&2; exit 1; }
}
accepted Number 'Shop::taken(order.plan)'
accepted Number 'Shop::taken((order.plan))'
accepted Number 'Shop::taken(asking.order.plan)'
accepted Number $'chosen = order.plan\n    Shop::taken(chosen)'
accepted 'darray[Number]' 'Shop::taken(order.plan[place])'
accepted 'darray[Number]' 'Shop::taken(asking.order.plan[place])'
accepted 'darray[darray[Number]]' 'Shop::taken(order.plan[place][0])'
accepted 'dict[i64, Number]' 'Shop::taken(order.plan[3])'
accepted 'fn(i64) -> i64' 'Shop::applied(order.plan)'
accepted 'fn(i64) -> i64' 'order.plan(1)'
accepted 'darray[fn(i64) -> i64]' 'Shop::applied(order.plan[place])'
accepted Planner 'Shop::applied(order.plan)'
accepted Planner $'chosen = order.plan\n    chosen(1)'

refused() {
    report "$1" "$2" "$3"
    grep -Fq 'can[Global]' <<< "$out" || { printf 'the effects of %s went unnoticed:\n%s\n' "$3" "$out" >&2; exit 1; }
}
refused "fn(i64) -> i64$Effects" '' 'Shop::applied(order.plan)'
refused "fn(i64) -> i64$Effects" '' 'order.plan(1)'
refused "darray[fn(i64) -> i64$Effects]" '' 'Shop::applied(order.plan[place])'
refused Number "$Effects" 'Shop::applied(Shop::plan)'
echo 'field named like function smoke OK'
