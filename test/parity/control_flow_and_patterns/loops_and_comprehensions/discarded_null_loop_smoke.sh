#!/usr/bin/env bash
# A `for` or `while` loop that yields `null` where nothing uses the value: the loop returns from
# its function, or the statements after it run. The backend declined such a loop, because `null`
# alone has no type.
#
# Usage: test/parity/control_flow_and_patterns/loops_and_comprehensions/discarded_null_loop_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURE="$REPO_ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/discarded_null_loop.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/discarded-null-loop.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "discarded null loop smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/loop" "$FIXTURE" > "$work/log" 2>&1 || fail "$level: rejected: $(grep -v warning "$work/log" | head -1)"
  "$work/loop" || fail "$level: exited $?"
done

echo "discarded null loop smoke OK"
