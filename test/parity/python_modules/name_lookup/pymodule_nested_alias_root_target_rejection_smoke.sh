#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
SOURCE="$ROOT/test/repro/python_modules/module_alias_lookup/pymodule_nested_alias_root_target_rejection.elisa"

# `using Left as X` sits inside `LeftAlias`. An alias target is read from the module the
# alias is written in, nearest module first, and only when no enclosing module declares
# `Left` does it name the top-level one (docs/language/types_and_control_flow/
# module-aliases.md). LeftAlias declares no `Left`, so `X` is the top-level `Left` and
# `X::Mode.High` is 2. Elisa-core resolves it the same way.
bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/root_target.o" "$SOURCE" >/dev/null
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule \
    -o "$WORK/root_target.json" "$SOURCE" >/dev/null
python3 - "$WORK/root_target.json" <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
functions = {row["name"]: row for row in manifest["functions"]}
assert functions["nested_root_target"]["parameters"] == [
    {"name": "value", "type": "i64", "default": "2"}
], functions["nested_root_target"]["parameters"]
PY

echo "pymodule nested alias root-target smoke OK"
