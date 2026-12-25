#!/usr/bin/env bash
# Of several functions with one name a call runs the one whose parameters take its arguments. That
# another one is declared first, or stands in a module that the call cannot see, decides nothing. A
# call that two of them take equally well is refused with the place of both. Every program runs,
# also after one that fails, and the failures are listed at the end.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/repro/functions_and_calls/overloads_and_arguments"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-functions-of-one-name.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=()
fail() {
    failures+=("$1")
    printf 'generic functions of one name: %s\n' "$1" >&2
    [[ $# -lt 2 ]] || cat "$2" >&2
}

for path in generic_functions_of_one_name functions_beside_a_protocol functions_that_may_change fallible_calls/labels_and_written_types static_handlers/copied_for_a_handler; do
    name="$(basename "$path")"
    for level in -O0 -O2; do
        bash "$STAGE1" "$level" -emit exe -o "$WORK/$name" "$FIXTURES/$path.elisa" > "$WORK/build.log" 2>&1 || { fail "$name does not build at $level" "$WORK/build.log"; continue; }
        status=0
        "$WORK/$name" || status=$?
        [[ "$status" == 0 ]] || fail "$status calls of $name run the wrong function at $level"
    done
done

# refused NAME CALLS FUNCTIONS: the lines of the calls that fit two functions, and those of the functions.
refused() {
    local name=$1 line
    if bash "$STAGE1" -emit obj -o "$WORK/refused.o" "$FIXTURES/$name.elisa" > "$WORK/refused.log" 2>&1; then
        fail "$name: a call that fits two functions was accepted"
        return
    fi
    for line in $2; do
        grep -Eq "$name.elisa:$line:.*two functions of this name take these arguments equally well" "$WORK/refused.log" || fail "$name: no message at the call in line $line" "$WORK/refused.log"
    done
    for line in $3; do
        grep -Eq "$name.elisa:$line:.*this is one of the functions" "$WORK/refused.log" || fail "$name: the function in line $line is not named" "$WORK/refused.log"
    done
}
refused two_generic_functions_fit "9" "2 5"
refused function_beside_an_implementation "16 19" "9 12"
# A function that a static handler copies is judged once, by its own requirement.
if bash "$STAGE1" -emit obj -o "$WORK/refused.o" "$FIXTURES/static_handlers/unmet_under_a_handler.elisa" > "$WORK/refused.log" 2>&1; then
    fail "unmet_under_a_handler: a type without the interface was accepted"
fi
[[ "$(grep -c 'does not satisfy required interface fact "Kept"' "$WORK/refused.log")" == 1 ]] || fail "unmet_under_a_handler: not refused once for \"Kept\"" "$WORK/refused.log"
[[ "${#failures[@]}" == 0 ]] || { printf 'generic functions of one name: %s failure(s):\n' "${#failures[@]}" >&2; printf '  %s\n' "${failures[@]}" >&2; exit 1; }
echo "generic functions of one name smoke OK"
