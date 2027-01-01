#!/usr/bin/env bash
# `value is Child` with the name of a whole enum holds for each of its cases and those of the enums that
# extend it, alone, negated and beside another test.
#
# Usage: test/parity/control_flow_and_patterns/pattern_matching/whole_enum_test_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export ELISA_STAGE1_BIN="${ELISAC:-$ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/whole-enum-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "whole enum test smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit exe -o "$work/program" "$ROOT/test/fixtures/derived_enums/whole_enum.elisa" \
    > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "the program does not compile at $level"; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 91 ] || fail "the sum is $status and not 91 at $level"
done
echo "whole enum test smoke OK"
