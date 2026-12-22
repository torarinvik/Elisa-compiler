#!/usr/bin/env bash
# Operators on structs, among them BigInt's, which should read as an integer's do, with operands
# from every place that holds a struct. Stage0 has no in-place or mixed-operand methods, so the
# programs check their own answers: each returns 0, or the number of the check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-struct-operators.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM HUP

for program in "$ROOT"/test/fixtures/backend/struct_operators/*.elisa "$ROOT"/test/differential/cases/numbers_and_casts/bigint_*.elisa; do
    name="$(basename "$program" .elisa)"
    for level in 0 2; do
        bash "$ROOT/scripts/elisac_stage1.sh" -emit exe "-O$level" -o "$work/$name" "$program" > "$work/build.log" 2>&1 || {
            printf '%s did not build at -O%s:\n%s\n' "$name" "$level" "$(cat "$work/build.log")" >&2
            exit 1
        }
        status=0
        "$work/$name" > "$work/output" || status=$?
        [[ "$status" == 0 ]] || { printf '%s at -O%s failed check %s\n' "$name" "$level" "$status" >&2; exit 1; }
    done
done
echo 'struct operator smoke OK'
