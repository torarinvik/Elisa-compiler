#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

python3 "$REPO_ROOT/test/proofs/parser/marker_owner_identity/check_block_lambda_context_owner_identity.py"

missing=$(printf 'def run() -> void:\n    _ = fn(value):\n        return value\n' | "$RPT")
grep -q 'block lambda requires an explicit return type or contextual function type' <<< "$missing"

typed=$(printf 'def run() -> void:\n    _ = fn(value) -> int:\n        return 1\n' | "$RPT")
grep -q '^D 0$' <<< "$typed"

collision=$("$RPT" < "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/block_lambda_context_owner_line_collision.elisa")
grep -q 'block lambda requires an explicit return type or contextual function type' <<< "$collision"

echo "block lambda context smoke OK" >&2
