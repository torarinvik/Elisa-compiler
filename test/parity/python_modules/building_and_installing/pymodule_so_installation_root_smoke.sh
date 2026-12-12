#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

# The driver run on its own, without the wrapper's ELISA_STAGE1_ROOT, ELISA_STAGE1_SELF or
# ELISA_RUNTIME_OBJ, and named as `./elisac-stage1` from inside its bin directory, so its
# argv[0] holds no `/bin/` to cut the root from, still finds the installation's runtime
# object and stub generator: it derives the root from where its own executable lives
# instead of falling back to the current directory.

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
DRIVER="$ROOT/bin/elisac-stage1"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -x "$DRIVER" \
      || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule-so installation root smoke SKIP (Python 3.14/Homebrew clang/runtime/driver unavailable)"
    exit 0
fi

# Building the same source twice must keep intermediates separate and
# preserve any ordinary object the caller has already built from the source.
SOURCE="$WORK/probe.elisa"
cp "$ROOT/test/repro/python_modules/structs_and_buffers/pymodule_bytes_probe.elisa" "$SOURCE"
printf 'existing object\n' > "$SOURCE.o"
mkdir "$WORK/first" "$WORK/second"
build_at() (
    cd "$ROOT/bin"
    env -u ELISA_STAGE1_ROOT -u ELISA_STAGE1_SELF -u ELISA_RUNTIME_OBJ \
        PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
        ELISA_PYMODULE_AUTO_RUNTIME=0 \
        ./elisac-stage1 -emit pymodule-so -o "$1/bytesprobe.cpython-314-darwin.so" "$SOURCE" >/dev/null
)
build_at "$WORK/first" &
first=$!
build_at "$WORK/second" &
second=$!
status=0
wait "$first" || status=$?
wait "$second" || status=$?
test "$status" -eq 0
test "$(cat "$SOURCE.o")" = "existing object"
test -f "$WORK/second/bytesprobe.cpython-314-darwin.so"

PYTHONPATH="$WORK/first" "$PYTHON_BIN" -P - <<'PY'
import bytesprobe

assert bytesprobe.count(b"abc\x00xyz") == 7
assert bytesprobe.echo(b"root") == b"root"
PY

echo "pymodule-so installation root smoke OK"
