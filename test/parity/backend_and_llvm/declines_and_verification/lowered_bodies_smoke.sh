#!/usr/bin/env bash
# Bodies that the checker accepts and the backend once declined, or that Stage0 refuses. Each
# program checks its own answers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
source "$ROOT/test/parity/shared/self_checking_programs.sh"

programs=()
while IFS= read -r program; do programs+=("$program"); done < <(find "$ROOT/test/fixtures/backend/lowered_bodies" -name '*.elisa' | sort)
run_self_checking_programs "${programs[@]}"
echo 'lowered bodies smoke OK'
