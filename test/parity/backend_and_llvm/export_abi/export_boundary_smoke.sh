#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

type_bad=$(printf 'struct Vec:\n    x: i32\nexport type Vec as VecFFI\n' | "$RPT")
grep -q 'must name a concrete C-ABI-compatible struct' <<< "$type_bad"

global_bad=$(printf 'const MAGIC = 1337\nexport global MAGIC as ctx_magic\n' | "$RPT")
grep -q 'must target a global' <<< "$global_bad"

array_bad=$(printf 'def pass_array(value: i32[4]) -> i32[4]:\n    return value\nexport fn pass_array_c(value: i32[4]) -> i32[4] = pass_array\n' | "$RPT")
grep -q 'is not C-ABI-compatible' <<< "$array_bad"

# C has no string view or growable container: a by-value one is refused as a parameter
# or a result, while a reference to one crosses as a plain pointer.
sview_bad=$(printf 'def same(left: sview, right: sview) -> bool:\n    return left == right\nexport fn same_c(left: sview, right: sview) -> bool = same\n' | "$RPT")
grep -q 'export func "same_c" is not C-ABI-compatible' <<< "$sview_bad"

darray_bad=$(printf 'def made() -> darray[u8]:\n    return []\nexport fn made_c() -> darray[u8] = made\n' | "$RPT")
grep -q 'export func "made_c" is not C-ABI-compatible' <<< "$darray_bad"

container_reference=$(printf 'def count(values: darray[u8]&) -> usize:\n    return values.count\nexport fn count_c(values: darray[u8]&) -> usize = count\n' | "$RPT")
if grep -q 'is not C-ABI-compatible' <<< "$container_reference"; then
    echo "a reference to a darray must cross the C boundary" >&2
    exit 1
fi

valid=$(printf 'struct Vec[T] layout(c):\n    x: mutable T\nexport type Vec[i32] as Vec2i\nglobal seed: i32 = 7\nexport global seed as ctx_seed\n' | "$RPT")
grep -q '^D 0$' <<< "$valid"

# An export hands on what C gives it, so it takes and returns what its function does.
SIGNATURES="$REPO_ROOT/test/parity/fixtures/export_signatures"
expect_refusal() {
    local report
    report="$("$RPT" < "$SIGNATURES/$1.refused.elisa")"
    grep -qF "$2" <<< "$report" || { echo "export boundary: $1 is not refused: $report" >&2; exit 1; }
}
expect_refusal parameters_of_the_function 'export func "add_numbers" and its target "Sums::add" do not take as many parameters: 1 against 2'
expect_refusal result_of_the_function 'export func "counted_items" and its target "counted" differ in the type they return'
expect_refusal result_of_another_kind 'export func "add_numbers" and its target "Sums::add" differ in the type they return'
expect_refusal result_of_another_struct 'export func "measure" and its target "measured" differ in the type they return'
expect_refusal result_that_may_be_null 'export func "found_letter" and its target "found" differ in the type they return'
expect_refusal result_that_is_left_out 'export func "found_letter" and its target "found" differ in the type they return'
expect_refusal parameter_that_is_written 'export func "cleared_numbers" and its target "cleared" differ in the type of parameter 1'
expect_refusal of_a_function_that_raises 'export func "counted_items" cannot call "counted", which may raise an error'
expect_refusal parameter_named_like_a_keyword '`error` is a reserved keyword and cannot be used as a name'
for accepted in "$SIGNATURES"/*.accepted.elisa; do
    report="$("$RPT" < "$accepted")"
    grep -q '^P 0$' <<< "$report" && grep -q '^D 0$' <<< "$report" || { echo "export boundary: $(basename "$accepted") is refused: $report" >&2; exit 1; }
done

echo "export boundary smoke OK" >&2
