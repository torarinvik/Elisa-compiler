#!/usr/bin/env bash
# gate-product: none
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"

python3 "$ROOT/scripts/semantic_parallel_audit/tests/test_semantic_parallel_gen.py"
python3 "$ROOT/scripts/semantic_parallel_audit/tests/test_semantic_parallel_fork_windows.py"
python3 "$ROOT/scripts/semantic_parallel_audit/tests/test_semantic_parallel_gate_regression.py"
python3 "$ROOT/scripts/semantic_parallel_audit/semantic_parallel_gen.py" --check
