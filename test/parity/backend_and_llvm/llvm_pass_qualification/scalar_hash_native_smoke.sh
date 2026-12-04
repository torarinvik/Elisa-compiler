#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
python3 "$ROOT/test/parity/backend_and_llvm/llvm_pass_qualification/scalar_hash_native_smoke.py"
