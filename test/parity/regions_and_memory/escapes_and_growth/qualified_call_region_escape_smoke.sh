#!/usr/bin/env bash
# A container-returning function called through its module (`Text::copy(...)`) allocates
# where it is called, exactly as a bare call does. Storing its result from inside a `region`
# block into a binding declared outside must be refused; the escape check used to look the
# callee up by bare name only and accepted it, leaving the binding in freed memory. A result
# used only inside its block still compiles and runs.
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
expected='reject_qualified.elisa:10: value in region "scratch" is stored into longer-lived region "<inferred>"; region "scratch" is freed first, leaving a dangling reference. Copy it into region "<inferred>" (or a region that outlives "<inferred>") before storing'

status=0
"$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/reject_qualified.elisa" > "$work/out.txt" 2>&1 || status=$?
actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" || true)"
[ "$status" -eq 1 ] && [ "$actual" == "$expected" ] || fail "reject_qualified: rc=$status
  expected: $expected
  actual:   $actual"

if ! "$ELISAC" -emit obj -o "$work/accept.o" "$FIXTURES/accept_qualified_inner.elisa" > "$work/out.txt" 2>&1; then
  fail "accept_qualified_inner: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
elif ! cc "$work/accept.o" "$RUNTIME" -o "$work/accept" 2> "$work/link.txt"; then
  fail "accept_qualified_inner: does not link"
elif ! "$work/accept"; then
  fail "accept_qualified_inner: exited $?"
fi

[ "$failures" -eq 0 ] || { echo "qualified call region escape smoke: $failures failure(s)" >&2; exit 1; }
echo "qualified call region escape smoke OK: the qualified escape is refused, the inner use runs"
