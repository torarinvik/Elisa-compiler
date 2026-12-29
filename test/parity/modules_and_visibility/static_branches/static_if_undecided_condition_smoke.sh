#!/usr/bin/env bash
# A condition of a `static if` that the compiler cannot work out stops the build at its place. The
# same program with conditions that it can work out is built and gives the right answer.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/modules_and_visibility/static_if_and_blocks/static_if_undecided_conditions.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-undecided-condition.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "static_if_undecided_condition_smoke FAIL: $1" >&2; exit 1; }

if "$STAGE1" -emit obj -o "$WORK/undecided.o" "$SOURCE" >"$WORK/out.txt" 2>&1; then
  fail "a condition without a value was built"
fi
[[ ! -e "$WORK/undecided.o" ]] || fail "an object was written"
grep -n '# undecided$' "$SOURCE" | cut -d: -f1 | sort >"$WORK/expected.txt"
sed -nE 's/^.*undecided_conditions\.elisa:([0-9]+):[0-9:-]+: the compiler cannot work out this `static if` condition.*/\1/p' "$WORK/out.txt" | sort >"$WORK/actual.txt"
diff "$WORK/expected.txt" "$WORK/actual.txt" >&2 || fail "other lines are refused than those marked: $(cat "$WORK/out.txt")"

sed -E -e 's/^(static (el)?if) .*# undecided$/\1 LARGE > 5:/' -e 's/^    static if .*# undecided$/    static if LARGE < 5:/' -e 's/i32: 2$/i32: 0/' "$SOURCE" >"$WORK/decided.elisa"
"$STAGE1" -emit exe -o "$WORK/decided" "$WORK/decided.elisa" >"$WORK/out.txt" 2>&1 || fail "conditions with a value are refused: $(cat "$WORK/out.txt")"
"$WORK/decided" || fail "another branch was taken: $?"
echo 'undecided static-if conditions smoke OK'
