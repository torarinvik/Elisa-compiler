#!/usr/bin/env bash
# A struct holding darrays stored into a field reached through a `mutable T&` parameter
# (`game.desk <- start(seed)`) must be built in the CALLER's region: the storing function
# takes the caller's region as a hidden parameter and frees no region of its own. A dangling
# read does not reliably fail at run time (a freed block keeps its bytes unless reused), so
# the IR is checked first; the fixture then runs and must exit 0.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/struct_field_store_region_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURE="$REPO_ROOT/test/repro/regions_and_arenas/region_blocks_and_growth/struct_field_store_through_ref.elisa"
GET_ELSE_FIXTURE="$REPO_ROOT/test/repro/regions_and_arenas/region_blocks_and_growth/struct_field_store_get_else_through_ref.elisa"
LITERAL_FIXTURE="$REPO_ROOT/test/repro/borrow_and_escape_suites/region_array_store/struct_literal_store_through_ref.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/struct-field-store-region.XXXXXX")"
trap 'rm -rf "$work"' EXIT

fail() { echo "struct field store region smoke FAIL: $1" >&2; exit 1; }
"$ELISAC" -emit llvm -o "$work/fixture.ll" "$FIXTURE" > /dev/null 2>&1 || fail "fixture does not compile to IR"
for function in reset_direct reset_through_named_deal; do
  body="$(awk "/^define .*@$function\\(/,/^}/" "$work/fixture.ll")"
  [ -n "$body" ] || fail "@$function not emitted"
  grep -q "^define .*@$function(ptr %0, ptr %1)" <<< "$body" || fail "@$function does not take the caller's region: $(head -1 <<< "$body")"
  ! grep -q 'arena_free' <<< "$body" || fail "@$function frees a region of its own"
done
"$ELISAC" -emit obj -o "$work/fixture.o" "$FIXTURE" > /dev/null 2>&1 || fail "fixture does not compile"
cc "$work/fixture.o" "$REPO_ROOT/build/runtime/elisacore_runtime.o" -o "$work/fixture" || fail "fixture does not link"
"$work/fixture" || fail "fixture exited $?"
# The same store through `get make() else ...` must thread the caller's region too.
"$ELISAC" -emit llvm -o "$work/get_else.ll" "$GET_ELSE_FIXTURE" > /dev/null 2>&1 || fail "get-else fixture does not compile to IR"
body="$(awk '/^define .*@adopt\(/,/^}/' "$work/get_else.ll")"
grep -q '^define .*@adopt(ptr %0, i64 %1, ptr %2)' <<< "$body" || fail "@adopt does not take the caller's region: $(head -1 <<< "$body")"
! grep -q 'arena_free' <<< "$body" || fail "@adopt frees a region of its own"
"$ELISAC" -emit obj -o "$work/get_else.o" "$GET_ELSE_FIXTURE" > /dev/null 2>&1 || fail "get-else fixture does not compile"
cc "$work/get_else.o" "$REPO_ROOT/build/runtime/elisacore_runtime.o" -o "$work/get_else" || fail "get-else fixture does not link"
"$work/get_else" || fail "get-else fixture exited $?"
# A struct literal keeps the arrays of its fields, and a part of a local is the local's, so
# each store takes the caller's region as well. Every array is read after freed memory was
# used again.
"$ELISAC" -emit llvm -o "$work/literal.ll" "$LITERAL_FIXTURE" > /dev/null 2>&1 || fail "struct literal fixture does not compile to IR"
for function in $(sed -nE 's/^def (store_[a-z_]+)\(.*/\1/p' "$LITERAL_FIXTURE"); do
  body="$(awk "/^define .*@$function\\(/,/^}/" "$work/literal.ll")"
  grep -q "^define .*@$function(ptr %0, ptr %1, ptr %2)" <<< "$body" || fail "@$function does not take the caller's region: $(head -1 <<< "$body")"
  ! grep -q 'arena_free' <<< "$body" || fail "@$function frees a region of its own"
done
for level in 0 2; do
  "$ELISAC" -emit obj "-O$level" -o "$work/literal.o" "$LITERAL_FIXTURE" > /dev/null 2>&1 || fail "struct literal fixture does not compile at -O$level"
  cc "$work/literal.o" "$REPO_ROOT/build/runtime/elisacore_runtime.o" -o "$work/literal" || fail "struct literal fixture does not link"
  "$work/literal" || fail "struct literal fixture exited $? at -O$level"
done
echo "struct field store region smoke OK: storing functions take the caller's region, fixture exits 0"
