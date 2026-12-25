#!/usr/bin/env bash
# A container-returning function called through its module (`Text::copy(...)`) allocates
# where it is called, exactly as a bare call does. Storing its result from inside a `region`
# block into a binding declared outside must be refused; the escape check used to look the
# callee up by bare name only and accepted it, leaving the binding in freed memory. A result
# used only inside its block still compiles and runs.
#
# Several modules may declare a function of one name, and only some return storage. A call
# counts as allocating only when it can reach one that does, whether by its path, from inside
# its module, or through an import or alias.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/qualified_call_region_escape_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/qualified_call_region_escape"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/qualified-call-region-escape.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
expected='reject_qualified.elisa:10:9-13: value in region "scratch" is stored into longer-lived region "<inferred>"; region "scratch" is freed first, leaving a dangling reference. Copy it into region "<inferred>" (or a region that outlives "<inferred>") before storing'

status=0
"$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/reject_qualified.elisa" > "$work/out.txt" 2>&1 || status=$?
actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" || true)"
[ "$status" -eq 1 ] && [ "$actual" == "$expected" ] || fail "reject_qualified: rc=$status
  expected: $expected
  actual:   $actual"

# The calls at these LINE:COLUMNS places return storage of the block they are made in.
expect_refused_returns() {
  local fixture="$1" places="$2" status=0 found
  "$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1 || status=$?
  found="$(sed -nE 's/^.*\.elisa:([0-9]+:[0-9-]+): value allocated in region "scratch" escapes via return.*/\1/p' "$work/out.txt" | tr '\n' ' ')"
  [ "$status" -eq 1 ] && [ "$found" == "$places " ] || fail "$fixture: rc=$status
  expected: $places
  actual:   $found"
}

expect_run() {
  local fixture="$1" run_status=0
  if ! "$ELISAC" -emit obj -o "$work/accept.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1; then
    fail "$fixture: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
  elif ! cc "$work/accept.o" "$RUNTIME" -o "$work/accept" 2> "$work/link.txt"; then
    fail "$fixture: does not link"
  else
    "$work/accept" || run_status=$?
    [ "$run_status" -eq 0 ] || fail "$fixture: exited $run_status"
  fi
}

expect_refused_returns reject_same_name '16:36-37 20:35-36 24:34-35'
expect_refused_returns reject_same_name_imported '18:37-38 26:28-29'
expect_run accept_qualified_inner
expect_run accept_same_name
expect_run accept_same_name_store
# What a callee grows in its caller's list lies where the owner of the list lies.
expect_run accept_same_name_growth

[ "$failures" -eq 0 ] || { echo "qualified call region escape smoke: $failures failure(s)" >&2; exit 1; }
echo "qualified call region escape smoke OK: escapes are refused, inner uses and same-named functions run"
