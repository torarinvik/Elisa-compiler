#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

ordinary=$(printf 'enum Expr:\n    Block(items: tail int)\n' | "$RPT")
grep -q 'tail payloads are only supported for packed enums' <<< "$ordinary"

packed=$(printf 'packed enum Expr:\n    Block(items: tail int)\n' | "$RPT")
grep -q '^D 0$' <<< "$packed"

echo "enum tail payload smoke OK" >&2
