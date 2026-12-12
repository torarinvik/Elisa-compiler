#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$ROOT/bin/elisac-stage1" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "threaded region ownership smoke FAIL (stage1/clang/runtime unavailable)" >&2
    exit 1
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/threaded.o" \
    "$ROOT/test/repro/regions_and_arenas/region_blocks_and_growth/region_threaded_nested_temporary.elisa" >/dev/null
"$CLANG" -fno-builtin -o "$WORK/threaded" "$WORK/threaded.o" \
    "$ROOT/build/runtime/elisacore_runtime.o" "$ROOT/scripts/pymodule_runtime_fallback.c"

set +e
"$WORK/threaded"
result=$?
set -e
if [[ "$result" -ne 42 ]]; then
    echo "threaded region ownership smoke FAIL: exit $result, want 42" >&2
    exit 1
fi

# Unlike the threaded parameter above, a local accumulator belongs to
# the function. Both an early return and the loop yield release it.
bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -emit llvm -O0 -o "$WORK/owned.ll" \
    "$ROOT/test/differential/cases/loops_and_control_flow/owned_loop_return.elisa"
awk '
    /^define .*@count_to\(/ { inside = 1 }
    inside && /^[^ ]+:/ { releases = 0 }
    inside && /call void @arena_free\(/ { releases++ }
    inside && /ret i64 / { exits++; if (releases != 1) bad = 1 }
    /^}/ { inside = 0 }
    END { exit (bad || exits != 2) }
' "$WORK/owned.ll" || { echo "missing or duplicate owned region release on loop exit" >&2; exit 1; }

echo "threaded region ownership smoke OK"
