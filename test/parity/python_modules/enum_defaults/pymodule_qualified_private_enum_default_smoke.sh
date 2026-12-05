#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

SOURCE="$REPO_ROOT/test/repro/python_modules/enum_lookup/pymodule_qualified_private_enum_default.elisa"
python3 "$REPO_ROOT/test/proofs/driver/pymodule_enum_visibility/check_pymodule_qualified_private_enum.py"
# Elisa-core has no `export pymodule` declaration, so it judges the program without it.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
sed '/^export pymodule/,$d' "$SOURCE" > "$WORK/without_export.elisa"
stage0="$("$ELISACORE_BIN" -emit semantic "$WORK/without_export.elisa" 2>&1 >/dev/null || true)"
stage1="$("$RPT" < "$SOURCE")"
grep -q '^P 0$' <<< "$stage1"
grep -qF 'is private to module' <<< "$stage0"
grep -qF 'is private to module' <<< "$stage1"
echo "qualified private enum default smoke OK"
