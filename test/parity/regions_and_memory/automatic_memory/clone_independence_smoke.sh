#!/usr/bin/env bash
# A clone shares nothing with the original: the entries of a dict or a set, the lists in the case of an
# enum, and what these hold in turn, in a struct, a list, a fixed array or an optional. Types that hold
# themselves are copied to the end. A Deque, which has no copy, is refused with a reason.
#
# Usage: test/parity/regions_and_memory/automatic_memory/clone_independence_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/clone_independence"
work="$(mktemp -d "${TMPDIR:-/tmp}/clone-independence.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "clone independence smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  ELISA_STAGE1_BIN="$ELISAC" bash "$REPO_ROOT/scripts/elisac_stage1.sh" "$level" -emit exe -o "$work/independent" "$FIXTURES/independent.elisa" \
    > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "the program does not compile at $level"; }
  status=0
  "$work/independent" || status=$?
  [ "$status" -eq 0 ] || fail "check $status of independent.elisa finds something shared at $level"
done

! ELISA_STAGE1_BIN="$ELISAC" bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit obj -o "$work/deque.o" "$FIXTURES/deque.elisa" > "$work/log" 2>&1 ||
  fail "a struct that holds a Deque is cloned"
grep -q '`clone()` has no copy of a part of this value, such as a Deque' "$work/log" || { cat "$work/log" >&2; fail "the refusal gives no reason"; }
echo "clone independence smoke OK"
