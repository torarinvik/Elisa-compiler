#!/usr/bin/env bash
# A clone allocates where it is made, so a clone made inside a `region` block lives in that
# region. Storing one into a binding declared outside the block must be refused, in each
# spelling (`x.clone()`, `clone(x)`, `clone[T](x)`), as a comprehension stored there is:
# stage1 used to accept it and leave the binding pointing at the freed region. A clone used
# only inside its block still compiles and runs. Stage0 crashes on the refused programs, so
# stage1's line is checked against the message the comprehension form already gives.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/clone_region_escape_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/clone_region_escape"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/clone-region-escape.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
expected_line() {
  echo "$1.elisa:8: value in region \"scratch\" is stored into longer-lived region \"<inferred>\"; region \"scratch\" is freed first, leaving a dangling reference. Copy it into region \"<inferred>\" (or a region that outlives \"<inferred>\") before storing"
}

for fixture in reject_method reject_function reject_typed; do
  status=0
  "$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1 || status=$?
  actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" || true)"
  [ "$status" -eq 1 ] && [ "$actual" == "$(expected_line "$fixture")" ] || fail "$fixture: rc=$status
  expected: $(expected_line "$fixture")
  actual:   $actual"
done

if ! "$ELISAC" -emit obj -o "$work/accept.o" "$FIXTURES/accept_inner.elisa" > "$work/out.txt" 2>&1; then
  fail "accept_inner: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
elif ! cc "$work/accept.o" "$RUNTIME" -o "$work/accept" 2> "$work/link.txt"; then
  fail "accept_inner: does not link"
elif ! "$work/accept"; then
  fail "accept_inner: exited $?"
fi

[ "$failures" -eq 0 ] || { echo "clone region escape smoke: $failures failure(s)" >&2; exit 1; }
echo "clone region escape smoke OK: 3 clone spellings refused, the inner clone runs"
