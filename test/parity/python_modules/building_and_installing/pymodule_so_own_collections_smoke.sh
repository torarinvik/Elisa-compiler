#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

# The driver run on its own, with no setting that says where LLVM is, still finds the
# llvm-nm and llvm-objcopy that keep a module's own copy of the standard library apart from
# the runtime object's. Without them the link reports every shared global name twice.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
[[ -x "$PYTHON_BIN" ]] || PYTHON_BIN="$(command -v "$ELISA_TOOL_PYTHON" || true)"
DRIVER="$ROOT/bin/elisac-stage1"
PYTHON_HEADERS="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("INCLUDEPY"))' 2>/dev/null || true)"

case "$(uname -s)" in
    Darwin) INSTALLED_LLVM=/opt/homebrew/opt/llvm/bin ;;
    Linux) INSTALLED_LLVM="/usr/lib/llvm-$("$LLVM_CONFIG" --version | cut -d. -f1)/bin" ;;
    *) INSTALLED_LLVM="" ;;
esac

if [[ ! -x "$DRIVER" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" || ! -f "$PYTHON_HEADERS/Python.h" \
      || ! -x "$INSTALLED_LLVM/clang" || ! -x "$INSTALLED_LLVM/llvm-nm" || ! -x "$INSTALLED_LLVM/llvm-objcopy" ]]; then
    echo "pymodule-so own collections smoke SKIP (driver/runtime/Python headers/installed LLVM unavailable)"
    exit 0
fi

env -u ELISA_LLVM_BIN_DIR -u LLVM_CONFIG -u ELISA_CLANG -u ELISA_LLVM_NM -u ELISA_LLVM_OBJCOPY -u PYTHON_CONFIG \
    PATH=/usr/bin:/bin PYTHON_BIN="$PYTHON_BIN" \
    "$DRIVER" -emit pymodule-so -o "$WORK/owncollections.so" \
    "$ROOT/test/repro/python_modules/exports_and_names/pymodule_own_collections.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" - <<'PYTHON'
import owncollections

assert owncollections.sum_of_squares(1001) == 333833500
# Exceed the region cache so stale collection entries refer to released storage.
for _ in range(1024):
    assert owncollections.round_trip(50) == list(range(50))
PYTHON

echo "pymodule-so own collections smoke OK"
