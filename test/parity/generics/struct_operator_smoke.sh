#!/usr/bin/env bash
# Operators on structs, among them BigInt's, which should read as an integer's do, with operands
# from every place that holds a struct. Stage0 has no in-place or mixed-operand methods, so the
# programs check their own answers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
source "$ROOT/test/parity/shared/self_checking_programs.sh"

run_self_checking_programs "$ROOT"/test/fixtures/backend/struct_operators/*.elisa "$ROOT"/test/differential/cases/numbers_and_casts/bigint_*.elisa
echo 'struct operator smoke OK'
