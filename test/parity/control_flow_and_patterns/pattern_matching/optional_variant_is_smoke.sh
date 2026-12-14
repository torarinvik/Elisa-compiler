#!/usr/bin/env bash
# `optional is Variant(fields)` tests presence and then the variant, at -O0 and -O2.
#
# Usage: test/parity/control_flow_and_patterns/pattern_matching/optional_variant_is_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
SOURCE="$REPO_ROOT/test/fixtures/backend/optional_variant_is.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/optional-variant-is.XXXXXX")"
trap 'rm -rf "$work"' EXIT

for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$SOURCE" > "$work/out.txt" 2>&1 || {
    echo "FAIL optional variant pattern $level: rejected" >&2; cat "$work/out.txt" >&2; exit 1; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 0 ] || { echo "FAIL optional variant pattern $level: exited $status" >&2; exit 1; }
done
echo "optional variant pattern smoke OK"
