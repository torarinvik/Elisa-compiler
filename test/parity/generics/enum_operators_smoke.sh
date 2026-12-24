#!/usr/bin/env bash
# The operators of an enum are those that the program declares for it (enum_operators_smoke.py).
#
# Usage: test/parity/generics/enum_operators_smoke.sh   (ELISA_STAGE1_BIN overrides bin/elisac-stage1)
set -euo pipefail
exec python3 "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/enum_operators_smoke.py"
