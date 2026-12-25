#!/usr/bin/env bash
# An enum holds nodes of a packed enum beside other fields, at -O0 and -O2.
#
# Usage: test/parity/control_flow_and_patterns/pattern_matching/enum_node_payload_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
SOURCE="$REPO_ROOT/test/fixtures/backend/enum_node_payloads.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/enum-node-payloads.XXXXXX")"
trap 'rm -rf "$work"' EXIT

for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$SOURCE" > "$work/out.txt" 2>&1 || {
    echo "FAIL enum node payload $level: rejected" >&2; cat "$work/out.txt" >&2; exit 1; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 0 ] || { echo "FAIL enum node payload $level: exited $status" >&2; exit 1; }
done
echo "enum node payload smoke OK"
