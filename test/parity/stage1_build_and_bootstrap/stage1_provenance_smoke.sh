#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"

python3 "$REPO_ROOT/scripts/stage1_build_support/test_stage1_provenance.py"
python3 "$REPO_ROOT/scripts/stage1_build_support/test_run_with_timeout.py"
python3 "$REPO_ROOT/scripts/stage1_build_support/test_stage0_progress.py"
python3 "$REPO_ROOT/scripts/stage1_build_support/test_processor_check.py"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$REPO_ROOT/bin/elisac-stage1"
echo "stage1 provenance smoke OK"
