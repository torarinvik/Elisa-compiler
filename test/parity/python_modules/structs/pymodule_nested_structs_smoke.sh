#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule nested structs smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/nested_structs.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/structs_and_buffers/pymodule_nested_structs.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import nested_structs

profile = {"id": 7, "address": {"city": "Oslo\x00fjord", "zip": 1234}, "label": "primary"}
assert nested_structs.roundtrip(profile) == profile
assert nested_structs.city(profile) == "Oslo\x00fjord"

try:
    nested_structs.roundtrip({"id": 7, "address": {"city": "Oslo\x00fjord"}, "label": "primary"})
except KeyError:
    pass
else:
    raise AssertionError("missing nested struct field should fail")

try:
    nested_structs.roundtrip({"id": 7, "address": {"city": "Oslo", "zip": 1234}, "label": "bad\x00label"})
except ValueError:
    pass
else:
    raise AssertionError("NUL-containing nested cstr field accepted")

print("pymodule nested structs smoke OK")
PY
