#!/usr/bin/env bash
# max, min and clamp of the standard library for every number type, and the type that a type
# parameter takes when arguments of different number types share it. Stage0's library has the
# three for usize only, so the programs check their own answers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
source "$ROOT/test/parity/shared/self_checking_programs.sh"

run_self_checking_programs "$ROOT"/test/fixtures/backend/number_ordering/*.elisa
echo 'number ordering smoke OK'
