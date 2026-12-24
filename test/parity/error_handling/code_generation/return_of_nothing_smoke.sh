#!/usr/bin/env bash
# `return f(x)` with an `f` that gives nothing, in a function that may raise. The compiler ended
# with an internal error there. The program ends with the number of the first wrong step.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/error_handling/error_unions_in_codegen/return_of_nothing.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-return-of-nothing.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; echo "return of nothing smoke FAIL: no program at $level" >&2; exit 1; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || { echo "return of nothing smoke FAIL: exit $status at $level" >&2; exit 1; }
done
echo "return of nothing smoke OK"
