#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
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
# Each reject_*.elisa has the sentences stage0 gives in reject_*.expected. It does not see the
# programs of reject_left_loops.elisa yet, nor all of reject_yielded_storage.elisa and
# reject_nested_frame_arrays.elisa.
#
# Calls are followed however many there are in between: the last part writes a chain and a circle
# of 200 functions that hand their argument on.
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
  elif ! cc $ELISA_LINK_EXE_FLAGS "$work/accept.o" "$RUNTIME" -o "$work/accept" 2> "$work/link.txt"; then
    fail "$name: does not link"
  else
    status=0
    "$work/accept" || status=$?
    [ "$status" -eq 0 ] || fail "$name: exited $status"
  fi
done

handed_on() { # NAME LAST: the last of 200 functions is LAST
  {
    for number in $(seq 0 198); do
      printf 'def step_%d(text: sview, left: i64) -> sview:\n    step_%d(text, left)\n\n' "$number" "$((number + 1))"
    done
    printf 'def step_199(text: sview, left: i64) -> sview:\n    %s\n\n' "$2"
    cat <<'PROGRAM'
def kept_too_long() -> i64 can[Memory.Allocate, Abort.Panic]:
    kept: mutable sview = ""
    region scratch:
        bytes: mutable darray[u8] = [65, 66]
        kept <- step_0(bytes.as_sview(), 3)
    kept.len.i64()

def kept_text() -> i64 can[Memory.Allocate, Abort.Panic]:
    kept: mutable sview = ""
    region scratch:
        bytes: mutable darray[u8] = [65, 66]
        kept <- step_0("text", bytes.count.i64())
    kept.len.i64()

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    (kept_too_long() + kept_text()).i32()
PROGRAM
  } > "$work/$1.elisa"
  local line
  line="$(grep -n 'kept <- step_0(bytes' "$work/$1.elisa" | cut -d: -f1)"
  ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit obj -o "$work/out.o" "$work/$1.elisa" > "$work/out.txt" 2>&1 || true
  grep -v 'warning:' "$work/out.txt" | sed "s|^.*/||" | cut -d: -f1-2 > "$work/actual.txt" || true
  [ "$(cat "$work/actual.txt")" == "$1.elisa:$line" ] || fail "$1: expected one refusal at line $line, got: $(tr '\n' ' ' < "$work/actual.txt")"
}
handed_on chain 'text'
handed_on circle 'text if left == 0 else step_0(text, left - 1)'

[ "$failures" -eq 0 ] || { echo "call result region smoke: $failures failure(s)" >&2; exit 1; }
echo "call result region smoke OK: borrowed results stay in their region, copies and the caller's views leave it"
