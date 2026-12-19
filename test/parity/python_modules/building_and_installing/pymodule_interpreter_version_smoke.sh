#!/usr/bin/env bash
# A pymodule-so file carries no ABI tag, so CPython loads it into any interpreter. The module
# must refuse one whose major.minor version differs from the headers it was built with, rather
# than run with another interpreter's object layouts.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

version_of() {
    "$1" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")' 2>/dev/null || true
}

BUILD_PYTHON="${PYTHON_BIN:-$(command -v python3 || true)}"
if [[ -z "$BUILD_PYTHON" || ! -x "$BUILD_PYTHON" ]]; then
    echo "pymodule interpreter version smoke SKIP (python3 unavailable)"
    exit 0
fi
BUILD_VERSION="$(version_of "$BUILD_PYTHON")"

LOAD_PYTHON=""
for candidate in ${ELISA_SECOND_PYTHON:-} python3.9 python3.10 python3.11 python3.12 python3.13 python3.14 /usr/bin/python3; do
    path="$(command -v "$candidate" || true)"
    [[ -n "$path" && -x "$path" ]] || continue
    version="$(version_of "$path")"
    if [[ -n "$version" && "$version" != "$BUILD_VERSION" ]]; then
        LOAD_PYTHON="$path"
        break
    fi
done

SOURCE="$WORK/version_check.elisa"
cat > "$SOURCE" <<'EOF'
def answer() -> i64:
    42

export pymodule version_check:
    fn answer
EOF

PYTHON_BIN="$BUILD_PYTHON" bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/version_check.so" "$SOURCE" >/dev/null 2>&1

load() {
    "$1" -c 'import importlib.util as u, sys
spec = u.spec_from_file_location("version_check", sys.argv[1])
try:
    module = u.module_from_spec(spec)
    spec.loader.exec_module(module)
except ImportError as error:
    print("refused:", error)
else:
    print("answer", module.answer())' "$WORK/version_check.so"
}

test "$(load "$BUILD_PYTHON")" = "answer 42"

if [[ -z "$LOAD_PYTHON" ]]; then
    echo "pymodule interpreter version smoke OK (built-for check only; no second Python version found)"
    exit 0
fi
OUTPUT="$(load "$LOAD_PYTHON")"
case "$OUTPUT" in
    "refused: this Elisa module was built for Python $BUILD_VERSION and cannot be loaded by Python "*) ;;
    *) echo "expected a refusal from Python $(version_of "$LOAD_PYTHON"), got: $OUTPUT" >&2; exit 1 ;;
esac
echo "pymodule interpreter version smoke OK"
