#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
python3 "$REPO_ROOT/test/proofs/semantic_type_checks/pattern_matching/check_variant_alias_owner_identity.py"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

report="$("$RPT" < "$REPO_ROOT/test/repro/control_flow_and_patterns/matching_and_state_machines/variant_alias_owner_line_zero.elisa")"
grep -qx 'P 0' <<< "$report"
grep -qx 'D 1' <<< "$report"
grep -Fq 'mutable global write requires can[Global] and has no explicit local effect grant; add can Global.Write' <<< "$report"
grep -qx 'S 1' <<< "$report"
echo 'variant-alias owner smoke OK'
