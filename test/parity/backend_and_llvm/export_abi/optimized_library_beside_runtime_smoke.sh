#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An optimized library that includes the standard library links beside the runtime object:
# its std functions and globals stay private, so only its exports are global. The std's
# globals used to stay external in every library, as if each were the runtime object, and
# the link failed with duplicate symbols such as the region caches.
#
# The same object also links ON ITS OWN, as a program and as a shared library: it carries
# weak definitions of the profiler hooks its arena calls, which the runtime object's
# definitions replace when it is linked beside it. Without them a library linked by
# another build, such as a Python extension's, failed on _elisa_profile_*.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
bash "$ROOT/scripts/build_runtime_object.sh" >/dev/null

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-optimized-library.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

cat > "$WORK/library.elisa" <<'SRC'
include "std:collections.elisa"

def less(left: i64, right: i64) -> bool:
    left < right

def smallest() -> i64:
    values: mutable darray[i64] = [42, 7, 19]
    sort(values, less)
    values[0]

export fn library_smallest() -> i64 = smallest
SRC
cat > "$WORK/caller.c" <<'SRC'
#include <stdint.h>
int64_t library_smallest(void);
int main(void) { return (int)library_smallest(); }
SRC

for optimization in 1 2; do
    "$STAGE1" -emit obj "-O$optimization" -o "$WORK/library.o" "$WORK/library.elisa" >"$WORK/compile.log" 2>&1 || {
        echo "optimized library smoke FAIL: compile at O$optimization" >&2; cat "$WORK/compile.log" >&2; exit 1
    }
    "${ELISA_CLANG:-clang}" $ELISA_LINK_EXE_FLAGS -o "$WORK/caller" "$WORK/caller.c" "$WORK/library.o" "$RUNTIME_OBJ" -lm >"$WORK/link.log" 2>&1 || {
        echo "optimized library smoke FAIL: link beside the runtime object at O$optimization" >&2; cat "$WORK/link.log" >&2; exit 1
    }
    set +e
    "$WORK/caller"
    status=$?
    set -e
    [[ "$status" == 7 ]] || { echo "optimized library smoke FAIL: caller exited $status at O$optimization, expected 7" >&2; exit 1; }
    "${ELISA_CLANG:-clang}" $ELISA_LINK_EXE_FLAGS -o "$WORK/alone" "$WORK/caller.c" "$WORK/library.o" -lm >"$WORK/link.log" 2>&1 || {
        echo "optimized library smoke FAIL: link without the runtime object at O$optimization" >&2; cat "$WORK/link.log" >&2; exit 1
    }
    set +e
    "$WORK/alone"
    status=$?
    set -e
    [[ "$status" == 7 ]] || { echo "optimized library smoke FAIL: caller without the runtime object exited $status at O$optimization, expected 7" >&2; exit 1; }
    "${ELISA_CLANG:-clang}" -shared -o "$WORK/library.so" "$WORK/library.o" -lm >"$WORK/link.log" 2>&1 || {
        echo "optimized library smoke FAIL: shared library without the runtime object at O$optimization" >&2; cat "$WORK/link.log" >&2; exit 1
    }
done
echo "optimized library smoke OK: an O1/O2 library with the std links beside the runtime object and on its own"
