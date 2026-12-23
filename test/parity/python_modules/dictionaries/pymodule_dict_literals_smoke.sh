#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule dict literals smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

# Private generic helper structs used to implement the native dictionary literal must not make
# the public manifest fail: no export reaches them, so the manifest leaves them out, while the
# exported functions remain fully representable.
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule \
    -o "$WORK/dict_literals.json" \
    "$ROOT/test/repro/python_modules/dictionaries/pymodule_dict_literals.elisa" >/dev/null
"$PYTHON_BIN" - "$WORK/dict_literals.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    manifest = json.load(handle)
assert manifest["module"] == "dict_literals"
assert [function["name"] for function in manifest["functions"]] == ["literal_i64", "comprehension_i64"]
assert [function["return"] for function in manifest["functions"]] == ["dict[i64,i64]"] * 2
assert manifest["structs"] == []
PY

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/dict_literals.so" \
    "$ROOT/test/repro/python_modules/dictionaries/pymodule_dict_literals.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import dict_literals

assert dict_literals.literal_i64() == {1: 40, 2: 2}
assert dict_literals.comprehension_i64() == {1: 2, 2: 4, 3: 6}
PY

echo "pymodule dict literals smoke OK"
