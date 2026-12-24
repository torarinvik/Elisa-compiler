#!/usr/bin/env bash
# The check knows the type of a name wherever the name comes from (types_of_names_smoke.py).
#
# Usage: test/parity/semantic_analysis/types_of_names/types_of_names_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
exec python3 "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/types_of_names_smoke.py"
