#!/usr/bin/env bash
# gate-product: none
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
python3 "$ROOT/test/proofs/semantic_infrastructure/incremental_options_and_queries/check_incremental_query_generation_refresh.py"
