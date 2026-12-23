#!/usr/bin/env bash
# What a cached call may raise is decided in the module that tries it: two modules with functions
# of the same names must not share each other's answers.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

fail() {
    echo "try noncall module facts smoke FAIL: $1" >&2
    exit 1
}

FIXTURE="$REPO_ROOT/test/repro/error_handling/try_import_visibility/try_noncall_module_facts.elisa"
expected="26:20-23: cannot propagate ReadError from a function returning SendError
30:20-23: try requires a fallible expression
49:20-23: cannot propagate SendError from a function returning ReadError"
output="$(bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit check "$FIXTURE" 2>&1 || true)"
actual="$(sed -n 's/^.*try_noncall_module_facts\.elisa:\([0-9]*:[0-9]*-[0-9]*: .*\)$/\1/p' <<< "$output" | grep -v ': warning: ' || true)"
[[ "$actual" == "$expected" ]] || fail "$output"

echo "try noncall module facts smoke OK: each module answers from its own declarations"
