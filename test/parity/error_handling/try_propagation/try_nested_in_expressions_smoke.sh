#!/usr/bin/env bash
# A propagating `try` nested in a larger expression -- an arm of a value `if`, an
# operand of a mutation in a loop, a call argument, the tail of a `_ =` block --
# yields the call's payload and propagates a failure after the deferred actions. The
# fixture checks every result itself and exits with the number of the first check
# that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/try_expressions/try_nested_in_expressions.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-try-nested-in-expressions.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "try_nested_in_expressions_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
echo 'try nested in expressions smoke OK'
