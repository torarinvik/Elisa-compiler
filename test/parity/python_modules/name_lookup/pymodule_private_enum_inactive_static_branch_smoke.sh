#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
SOURCE="$ROOT/test/repro/python_modules/enum_lookup/pymodule_private_enum_inactive_static_branch.elisa"

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/private_enum_inactive_static_branch.json" "$SOURCE" >/dev/null
python3 - "$WORK/private_enum_inactive_static_branch.json" <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["module"] == "private_enum_inactive_static_branch"
functions = {row["name"]: row for row in manifest["functions"]}
assert functions["selected_public_enum"]["parameters"] == [
    {"name": "value", "type": "i64", "default": "22"}
]
assert functions["selected_public_enum_qualified"]["parameters"] == [
    {"name": "value", "type": "i64", "default": "22"}
]
assert functions["selected_static_alias"]["parameters"] == [
    {"name": "value", "type": "i64", "default": "52"}
]
PY

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-pyi -o "$WORK/private_enum_inactive_static_branch.pyi" "$SOURCE" >/dev/null
grep -Fq 'def selected_public_enum(value: int = 22) -> int: ...' "$WORK/private_enum_inactive_static_branch.pyi"
grep -Fq 'def selected_public_enum_qualified(value: int = 22) -> int: ...' "$WORK/private_enum_inactive_static_branch.pyi"
grep -Fq 'def selected_static_alias(value: int = 52) -> int: ...' "$WORK/private_enum_inactive_static_branch.pyi"
python3 -m py_compile "$WORK/private_enum_inactive_static_branch.pyi"

echo "pymodule inactive-private-enum static-branch smoke OK"
