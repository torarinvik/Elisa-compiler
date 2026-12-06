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

echo "export boundary smoke OK" >&2
