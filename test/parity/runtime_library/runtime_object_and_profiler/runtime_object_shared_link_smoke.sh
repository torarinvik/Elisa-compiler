#!/usr/bin/env bash
# The runtime object must link into a shared object, because `-emit pymodule-so` puts
# it in a Python extension module. On Linux that needs position-independent code.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/runtime-shared.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "runtime object shared link smoke FAIL: $1" >&2; exit 1; }
[[ -f "$RUNTIME" ]] || fail "runtime object unavailable: $RUNTIME"
CLANG="${ELISA_CLANG:-$(command -v clang || true)}"
[[ -x "$CLANG" ]] || { echo "runtime object shared link smoke SKIP: clang unavailable"; exit 0; }

if [[ "$(uname -s)" == "Darwin" ]]; then
    flags=(-bundle -undefined dynamic_lookup)
else
    flags=(-shared -fPIC -Wl,--unresolved-symbols=ignore-all)
fi
"$CLANG" "${flags[@]}" -o "$WORK/runtime.so" "$RUNTIME" >"$WORK/link.log" 2>&1 || {
    cat "$WORK/link.log" >&2
    fail "the runtime object does not link into a shared object"
}
echo "runtime object shared link smoke OK"
