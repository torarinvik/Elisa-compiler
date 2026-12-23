#!/usr/bin/env bash
# The memory that a Python wrapper hands to an exported function, for every kind of result and error.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
SMOKE="$ROOT/test/parity/python_modules/errors/pymodule_call_memory_smoke.py"
export PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
export PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
export ELISA_CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$ELISA_CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule call memory smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

"$PYTHON_BIN" -P "$SMOKE" write "$WORK/call_memory.elisa"
for level in -O0 -O2; do
    mkdir "$WORK/$level"
    bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit pymodule-so -o "$WORK/$level/call_memory.so" "$WORK/call_memory.elisa" >/dev/null
    PYTHONPATH="$WORK/$level" "$PYTHON_BIN" -P "$SMOKE" run
done
echo "pymodule call memory smoke OK"
