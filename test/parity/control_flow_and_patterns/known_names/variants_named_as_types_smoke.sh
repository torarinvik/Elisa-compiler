#!/usr/bin/env bash
# A variant `Enum.Name(..)` and a method `value.name()` keep their meaning whatever a type, a constant
# or a function of another module is called. Every program runs, also after one that fails, and the
# failures are listed at the end.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/repro/enums_and_constants/variants_named_as_types"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-variants-named-as-types.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=()
fail() {
    failures+=("$1")
    printf 'variants named as types: %s\n' "$1" >&2
    [[ $# -lt 2 ]] || cat "$2" >&2
}

for name in variant_named_as_a_private_type variant_named_as_a_private_type_control private_enum_beside_types private_constant_and_function imported_type_beside_a_private_one method_named_as_a_private_type; do
    for level in -O0 -O2; do
        bash "$STAGE1" "$level" -emit exe -o "$WORK/$name" "$FIXTURES/$name.elisa" > "$WORK/build.log" 2>&1 || { fail "$name does not build at $level" "$WORK/build.log"; continue; }
        status=0
        "$WORK/$name" || status=$?
        [[ "$status" == 0 ]] || fail "$name ends with $status at $level"
    done
done

# The type of another module must not give the constant the value 4.
if bash "$STAGE1" -emit exe -o "$WORK/refused" "$FIXTURES/constant_from_a_function.elisa" > "$WORK/refused.log" 2>&1; then
    fail "constant_from_a_function: a constant that no conversion gives was accepted"
elif ! grep -Eq "constant_from_a_function.elisa:[0-9]+:.*TALL" "$WORK/refused.log"; then
    fail "constant_from_a_function: the message does not name the constant" "$WORK/refused.log"
fi
if bash "$STAGE1" -emit obj -o "$WORK/refused.o" "$FIXTURES/conversion_to_a_type_out_of_sight.elisa" > "$WORK/refused.log" 2>&1; then
    fail "conversion_to_a_type_out_of_sight: accepted"
fi
for line in 13 16 19; do
    grep -Eq "conversion_to_a_type_out_of_sight.elisa:$line:.*field access requires struct type, got usize" "$WORK/refused.log" || fail "conversion_to_a_type_out_of_sight: line $line is not refused" "$WORK/refused.log"
done
[[ "${#failures[@]}" == 0 ]] || { printf 'variants named as types: %s failure(s):\n' "${#failures[@]}" >&2; printf '  %s\n' "${failures[@]}" >&2; exit 1; }
echo "variants named as types smoke OK"
