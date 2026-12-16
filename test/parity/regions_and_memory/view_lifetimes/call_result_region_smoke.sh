#!/usr/bin/env bash
# A call that hands back a view of its argument borrows what the argument borrows. Returning
# such a result from the `region` the argument lives in must be refused, however the function is
# named (bare, imported, qualified, as a method, generic) and whatever holds the result (a local,
# a struct, a tuple, an optional); stage1 accepted all of them and the caller read freed memory.
# A result that copies, or that borrows from the caller, still compiles and runs.
#
# Only a fixed array keeps its elements in the frame: a slice of one is refused, a slice of a
# list or of another view is not.
#
# The last part: a `view[u8]` given for an `sview` parameter is a type mismatch. stage1 let it
# through to the backend, which then made invalid LLVM IR.
#
# Each reject_*.elisa has the sentences stage0 gives in reject_*.expected.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/call_result_region_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/call_result_region_facts"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/call-result-region.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for fixture in "$FIXTURES"/reject_*.elisa; do
  name="$(basename "$fixture" .elisa)"
  status=0
  ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit obj -o "$work/out.o" "$fixture" > "$work/out.txt" 2>&1 || status=$?
  grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" > "$work/actual.txt" || true
  [ "$status" -eq 1 ] || fail "$name: rc=$status, expected 1"
  diff -u "$FIXTURES/$name.expected" "$work/actual.txt" >&2 || fail "$name: other diagnostics than stage0"
done

for fixture in "$FIXTURES"/accept_*.elisa; do
  name="$(basename "$fixture" .elisa)"
  if ! "$ELISAC" -emit obj -o "$work/accept.o" "$fixture" > "$work/out.txt" 2>&1; then
    fail "$name: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
  elif ! cc "$work/accept.o" "$RUNTIME" -o "$work/accept" 2> "$work/link.txt"; then
    fail "$name: does not link"
  else
    status=0
    "$work/accept" || status=$?
    [ "$status" -eq 0 ] || fail "$name: exited $status"
  fi
done

[ "$failures" -eq 0 ] || { echo "call result region smoke: $failures failure(s)" >&2; exit 1; }
echo "call result region smoke OK: borrowed results stay in their region, copies and the caller's views leave it"
