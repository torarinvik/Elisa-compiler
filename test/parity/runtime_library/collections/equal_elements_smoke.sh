#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `equal_elements` of the standard library compares two lists of any elements that have `==`, and
# compares bytes with one comparison of memory instead of a loop.
# Usage: test/parity/runtime_library/collections/equal_elements_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
export ELISA_RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}"
source "$REPO_ROOT/test/parity/shared/run_timeout.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/equal-elements.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "equal elements smoke FAIL: $*" >&2; exit 1; }

for level in 0 2; do
  "$ELISAC" "-O$level" -emit exe -o "$work/lists" "$REPO_ROOT/test/parity/fixtures/equal_elements/lists_run.elisa" > "$work/out.txt" 2>&1 ||
    fail "refused at -O$level: $(grep -v 'warning:' "$work/out.txt" | head -3 || true)"
  elisa_run_timeout 20 "$work/lists" || fail "case $? is wrong at -O$level"
done

printf 'include "std:collections.elisa"\ndef alike(count: i32) -> i32:\n    can Memory.Allocate, Abort.Panic:\n        first: darray[u8] = [1.u8() for _ in 0..<count]\n        second: darray[u8] = [1.u8() for _ in 0..<count + 1]\n        1 if equal_elements(first[:], second[1:]) else 0\nexport fn bytes_alike(count: i32) -> i32 = alike\n' > "$work/bytes.elisa"
"$ELISAC" -O2 -emit llvm -o "$work/bytes.ll" "$work/bytes.elisa" > "$work/out.txt" 2>&1 || fail "no IR: $(grep -v 'warning:' "$work/out.txt" | head -3 || true)"
grep -Eq 'call .*@(memcmp|bcmp|ctx_string_views_eq|string_views_eq)' "$work/bytes.ll" || fail "bytes are not compared as memory"
echo "equal elements smoke OK: lists are equal by length and elements, and bytes are compared as memory"
