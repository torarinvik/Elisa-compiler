#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
SOURCE="$ROOT/test/repro/python_modules/enum_lookup/pymodule_root_beats_selective_import.elisa"

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule \
    -o "$WORK/root_beats_selective_import.json" "$SOURCE" >/dev/null
python3 - "$WORK/root_beats_selective_import.json" <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["module"] == "root_beats_selective_import"
functions = {row["name"]: row for row in manifest["functions"]}
assert functions["root_beats_import"]["parameters"] == [
    {"name": "value", "type": "i64", "default": "47"}
]
PY

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-pyi \
    -o "$WORK/root_beats_selective_import.pyi" "$SOURCE" >/dev/null
grep -Fq 'def root_beats_import(value: int = 47) -> int: ...' \
    "$WORK/root_beats_selective_import.pyi"
python3 -m py_compile "$WORK/root_beats_selective_import.pyi"

# -emit obj compiles the same program: the parameter type resolves to the top-level enum.
bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/root_beats_selective_import.o" "$SOURCE" >/dev/null
