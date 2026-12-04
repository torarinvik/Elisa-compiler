#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

# With the runtime object missing and ELISA_PYMODULE_AUTO_RUNTIME=0, -emit pymodule-so fails
# and its hint says to unset the switch, the one setting that stopped it building the object.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" ]]; then
    echo "pymodule-so missing runtime hint smoke SKIP (Python 3.14/Homebrew clang unavailable)"
    exit 0
fi

if PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    ELISA_RUNTIME_OBJ="$WORK/absent/elisacore_runtime.o" ELISA_PYMODULE_AUTO_RUNTIME=0 \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/bytesprobe.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/structs_and_buffers/pymodule_bytes_probe.elisa" >"$WORK/out.txt" 2>&1; then
    echo "pymodule-so missing runtime hint smoke FAIL: compiled without a runtime object" >&2
    exit 1
fi

if ! grep -q "requires the runtime object at $WORK/absent/elisacore_runtime.o" "$WORK/out.txt" \
    || ! grep -q "unset ELISA_PYMODULE_AUTO_RUNTIME" "$WORK/out.txt"; then
    echo "pymodule-so missing runtime hint smoke FAIL: unexpected diagnostic" >&2
    cat "$WORK/out.txt" >&2
    exit 1
fi

echo "pymodule-so missing runtime hint smoke OK"
