#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `dst.extend(make())` copies a call's elements into a parameter's storage. The call is bound
# to the parameter's region (the callee takes it as a hidden argument), so nothing escapes,
# whatever the element type: stage0 accepts every such extend and so must stage1, and the
# programs must run. The same holds when the returned darray of plain values is bound to a local
# first. Extending with a LOCAL container of references or views does escape; stage1 must print
# stage0's line and span. Pushing a bound byte darray stores the darray itself and must be
# rejected (stage1's wording for that store still differs from stage0's). A byte darray that
# is threaded through calls keeps no view of what the calls copied into it, while a structure
# with a view field does. What a function stores, returns or takes is judged by its own
# declaration, not by a namesake in another module, and numbers copied out of a local array
# hold nothing of it. A view of local bytes that is stored in an array, optional, tuple,
# dictionary or struct inside what the caller passed escapes too, whether or not some struct of
# the program has a view as a field of its own. A library function named `push`, `extend` or `clone`
# for a type of its own changes none of this, and neither does a struct with a view that nothing
# uses: a call this check cannot follow stores a view only where the type of what it is given has
# room for one: a number in a view of numbers has none. What a call gives back is judged part by
# part: a value threaded through it as `lmut` holds what the function stores there, and each result
# what the function returns there.
# A name that is also an alias of the type stands for that type, and numbers that a loop takes out
# of an array in a `region` block may be stored outside it, while views may not.
# A function that only reads a view beside what the caller passed keeps nothing of it, though it
# builds arrays and enum values of both, asks a query or reads the bits of a `bitset` field.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/extend_escape_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/extend_escape"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/extend-escape.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
expect_run() {
  local fixture="$1"
  if ! "$ELISAC" -emit obj -o "$work/$fixture.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1; then
    fail "$fixture: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
  elif ! cc $ELISA_LINK_EXE_FLAGS "$work/$fixture.o" "$RUNTIME" -o "$work/$fixture" 2> "$work/link.txt"; then
    fail "$fixture: does not link"
  elif ! "$work/$fixture"; then
    fail "$fixture: exited $?"
  fi
}
expect_rejection() {
  local fixture="$1" expected="$2" status=0 actual
  "$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1 || status=$?
  actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" || true)"
  [ "$status" -eq 1 ] && [ "$actual" == "$expected" ] || fail "$fixture: rc=$status
  expected: $expected
  actual:   $actual"
}

for fixture in accept_returned_bytes accept_returned_rows accept_returned_views accept_two_receivers accept_bound_bytes accept_pushed_call accept_threaded_bytes accept_namesakes accept_local_elements accept_stored_views accept_bound_results accept_unused_holder accept_aliased_name accept_region_numbers accept_number_in_view accept_read_beside_holder; do
  expect_run "$fixture"
done
expect_rejection reject_local_rows 'reject_local_rows.elisa:9:23-27: value in region "<inferred>" is stored into longer-lived region "<region of buffer>"; region "<inferred>" is freed first, leaving a dangling reference. Copy it into region "<region of buffer>" (or a region that outlives "<region of buffer>") before storing'
expect_rejection reject_bound_views 'reject_bound_views.elisa:12:23-28: value in region "<inferred>" is stored into longer-lived region "<region of buffer>"; region "<inferred>" is freed first, leaving a dangling reference. Copy it into region "<region of buffer>" (or a region that outlives "<region of buffer>") before storing'
expect_rejection reject_bound_bytes_push 'reject_bound_bytes_push.elisa:12:19-22: value in region "<inferred>" is stored into longer-lived region "<region of rows>"; region "<inferred>" is freed first, leaving a dangling reference. Copy it into region "<region of rows>" (or a region that outlives "<region of rows>") before storing'
through_argument='value escapes its inferred region via store into longer-lived storage through argument 1; the region is freed at scope exit. Give it an explicit lifetime — copy it into a caller-provided region param (def f[@r] ... -> ... @r) or a longer-lived region'
expect_rejection reject_threaded_holders "reject_threaded_holders.elisa:15:23-24: $through_argument"
expect_rejection reject_namesakes "reject_namesakes.elisa:24:37-38: $through_argument
reject_namesakes.elisa:25:45-46: $through_argument
reject_namesakes.elisa:26:36-37: $through_argument"
expect_rejection reject_local_elements "reject_local_elements.elisa:17:26-30: $through_argument"
stored="${through_argument/ through argument 1/}"
expect_rejection reject_stored_views "reject_stored_views.elisa:32:37-38: $through_argument
reject_stored_views.elisa:33:35-36: $stored
reject_stored_views.elisa:34:23-24: $stored
reject_stored_views.elisa:35:63-64: $through_argument
reject_stored_views.elisa:36:38-39: $stored
reject_stored_views.elisa:37:32-33: $through_argument
reject_stored_views.elisa:38:40-41: $through_argument
reject_stored_views.elisa:39:43-44: $through_argument
reject_stored_views.elisa:45:36-37: $through_argument
reject_stored_views.elisa:46:21-22: $through_argument
reject_stored_views.elisa:50:41-42: $through_argument"
expect_rejection reject_bound_results "reject_bound_results.elisa:61:68-69: $through_argument
reject_bound_results.elisa:62:72-73: $through_argument
reject_bound_results.elisa:63:70-71: $through_argument
reject_bound_results.elisa:64:67-68: $through_argument
reject_bound_results.elisa:65:81-82: $through_argument
reject_bound_results.elisa:66:85-86: $through_argument"
expect_rejection reject_called_holders "reject_called_holders.elisa:17:31-32: $through_argument
reject_called_holders.elisa:21:41-42: $through_argument
reject_called_holders.elisa:26:21-22: value in region \"<inferred>\" is stored into longer-lived region \"<region of names>\"; region \"<inferred>\" is freed first, leaving a dangling reference. Copy it into region \"<region of names>\" (or a region that outlives \"<region of names>\") before storing"
expect_rejection reject_aliased_name "reject_aliased_name.elisa:22:39-40: $through_argument"
expect_rejection reject_kept_beside_holder "reject_kept_beside_holder.elisa:41:31-32: $through_argument
reject_kept_beside_holder.elisa:42:34-35: $through_argument
reject_kept_beside_holder.elisa:43:36-37: $through_argument
reject_kept_beside_holder.elisa:44:34-35: $through_argument"
expect_rejection reject_region_views 'reject_region_views.elisa:7:18-19: value in region "scope" is stored into "given", which outlives the region; region "scope" is freed first, leaving a dangling reference. Copy the value out of region "scope" (or declare "given" inside the region block) instead'

[ "$failures" -eq 0 ] || { echo "extend escape smoke: $failures failure(s)" >&2; exit 1; }
echo "extend escape smoke OK: 5 extends of returned darrays and a pushed call run; the local-rows and bound-views extends and the bound push match stage0; namesakes and copied elements are judged by their own declarations; views stored inside containers escape"
