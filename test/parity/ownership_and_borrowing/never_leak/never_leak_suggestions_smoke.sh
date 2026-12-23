#!/usr/bin/env bash
# Every rewrite that -Wnever-leak suggests can be pasted: the program compiles with it, and its
# result stays the same.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/ownership/never_leak"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-never-leak.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "FAIL $1" >&2; exit 1; }

programs=("$FIXTURES/suggestions.elisa" "$FIXTURES/illegal.elisa" "$FIXTURES/illegal_stage1.elisa")
for program in "${programs[@]}"; do
  name="$(basename "$program")"
  "$STAGE1" -O0 -emit exe -o "$WORK/program" "$program" >"$WORK/build.log" 2>&1 || fail "$name is not built: $(grep -v 'warning:' "$WORK/build.log" | head -n 1)"
  "$WORK/program" || fail "$name ends with $?"
done
python3 "$ROOT/test/parity/ownership_and_borrowing/never_leak/never_leak_suggestions.py" "$STAGE1" "$WORK" "${programs[@]}" || fail "a suggested rewrite is wrong"
echo "never-leak suggestions smoke OK"
