#!/usr/bin/env bash
# A value of an enum is one of an enum that extends it only where a test has shown it: accepted behind
# the test, and refused without one, after a change of the value, and where only one way has the test.
#
# Usage: test/parity/control_flow_and_patterns/pattern_matching/derived_enums_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FIXTURES="$ROOT/test/fixtures/derived_enums"
export ELISA_STAGE1_BIN="${ELISAC:-$ROOT/bin/elisac-stage1}" ELISA_DIAGNOSTIC_STYLE=plain
work="$(mktemp -d "${TMPDIR:-/tmp}/derived-enums.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "derived enums smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit exe -o "$work/program" "$FIXTURES/tested.elisa" \
    > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "a tested value is refused at $level"; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "check $status of tested.elisa is wrong at $level"
done

! bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$work/refused.o" "$FIXTURES/untested.elisa" > "$work/log" 2>&1 ||
  fail "a value that nothing has tested is accepted"
lines="$(sed -nE 's/^.*untested\.elisa:([0-9]+):[0-9-]+: .*Child.*/\1/p' "$work/log" | sort -nu | tr '\n' ' ')"
[ "$lines" = "23 26 29 34 38 41 44 48 51 54 58 64 70 73 78 83 88 " ] || { cat "$work/log" >&2; fail "refused at lines '$lines'"; }
grep -q 'variable "other" expects Child, got Base; Base.Red, Base.Blue, Other.Cyan are no cases of Child; take the value in an arm "Child other:" of a match, or test a name with "is Child" first' "$work/log" ||
  { cat "$work/log" >&2; fail "the refusal does not show the test"; }
echo "derived enums smoke OK"
