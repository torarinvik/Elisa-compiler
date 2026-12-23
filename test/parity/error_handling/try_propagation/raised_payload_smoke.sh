#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The memory of a raised error. Its values were worked out after the function's regions had ended
# and its deferred blocks had run, so they read both too late. An array in an enum or a fixed array,
# or from a generic function, was freed before the caller read it. And a function that could raise
# any struct built its own temporaries in the caller's memory, where they piled up.
#
# Usage: test/parity/error_handling/try_propagation/raised_payload_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
FIXTURES="$REPO_ROOT/test/parity/fixtures/raised_payload"
work="$(mktemp -d "${TMPDIR:-/tmp}/raised-payload.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "raised payload smoke FAIL: $*" >&2; exit 1; }

for level in 0 2; do
  for program in values_run memory_run; do
    "$ELISAC" "-O$level" -emit obj -o "$work/$program.o" "$FIXTURES/$program.elisa" > "$work/out.txt" 2>&1 ||
      fail "$program.elisa at -O$level refused: $(grep -v 'warning:' "$work/out.txt" | head -3 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/$program.o" "$RUNTIME" -o "$work/$program"
    "$work/$program" || fail "$program.elisa at -O$level: case $? in its main is wrong"
  done
done
echo "raised payload smoke OK: values and memory at -O0 and -O2"
