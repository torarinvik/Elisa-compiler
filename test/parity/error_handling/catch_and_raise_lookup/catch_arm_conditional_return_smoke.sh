#!/usr/bin/env bash
# A catch arm that ends in `return ... if condition` yields no value when the condition is
# false, so stage1 rejects it as stage0 does; an unconditional `return` stays accepted.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT="$ROOT"
export ELISA_STAGE1_BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
export ELISA_RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
source "$ROOT/test/parity/shared/build_parse_report.sh"

FIXTURES="$ROOT/test/repro/error_handling/catch_aliases_and_branches"
rejected=$("$RPT" < "$FIXTURES/catch_arm_conditional_return_rejected.elisa")
grep -q 'match expression arm must end with an expression' <<< "$rejected"
accepted=$("$RPT" < "$FIXTURES/catch_arm_unconditional_return.elisa")
if grep -q 'match expression arm must end with an expression' <<< "$accepted"; then
    echo "unconditional return in a catch arm was rejected" >&2
    exit 1
fi

echo "catch arm conditional return smoke OK" >&2
