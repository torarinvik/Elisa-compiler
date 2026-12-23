#!/usr/bin/env bash
# The `ensure` of a function is about its own result, not about what a lambda inside it returns.
# Stage1 used to check both and stopped a correct program at -O0.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in 0 2; do
    ELISACORE_FORCE_CONTRACTS=1 bash "$ROOT/scripts/elisac_stage1.sh" "-O$level" -emit exe -o "$WORK/program" \
        "$ROOT/test/repro/contracts_and_refinements/refinements_and_laws/lambda_return_ensure.elisa" >"$WORK/build.log" 2>&1 || {
        cat "$WORK/build.log" >&2
        echo "lambda return ensure smoke FAIL: no program at -O$level" >&2
        exit 1
    }
    "$WORK/program" || { echo "lambda return ensure smoke FAIL: the program stops at -O$level" >&2; exit 1; }
done
echo "lambda return ensure smoke OK: a lambda is not held to the ensure around it"
