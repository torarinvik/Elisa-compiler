#!/usr/bin/env bash
# Two builds of the runtime object from the same sources are the same file, whatever process
# and directory they were built in. Every program is linked with this object, so without that
# no two builds of the compiler itself can be compared as whole files.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/runtime-reproducible.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "runtime object reproducible smoke FAIL: $1" >&2; exit 1; }
for build in first second; do
    ELISA_RUNTIME_OBJ="$WORK/$build/runtime.o" ELISA_RUNTIME_OPT_LEVEL=-O0 \
        bash "$ROOT/scripts/build_runtime_object.sh" >"$WORK/$build.log" 2>&1 || {
        cat "$WORK/$build.log" >&2
        fail "the $build build did not finish"
    }
done
cmp "$WORK/first/runtime.o" "$WORK/second/runtime.o" || fail "two builds of the same sources differ"
echo "runtime object reproducible smoke OK"
