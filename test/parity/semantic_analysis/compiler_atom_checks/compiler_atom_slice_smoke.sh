#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
python3 "$ROOT/test/parity/semantic_analysis/compiler_atom_checks/compiler_atom_slice_smoke.py"
