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
"$CLANG" $ELISA_LINK_EXE_FLAGS -fno-builtin -o "$WORK/threaded" "$WORK/threaded.o" \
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

# Lifetime parameters do not require layout arguments at construction.
cat >"$WORK/inferred.elisa" <<'ELISA'
struct Queue[@owner]:
    values: mutable darray[i64]

def append[@r](queue: mutable Queue& @r, value: i64) -> void can[Memory.Allocate, Abort.Panic]:
    queue.values <- queue.values.push(value)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    queue: mutable Queue = Queue{values: []}
    append(&queue, 41)
    append(&queue, 1)
    0 if queue.values.count == 2 and queue.values[0] + queue.values[1] == 42 else 1
ELISA
for opt in -O0 -O2; do
    bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict "$opt" -emit obj -o "$WORK/inferred.o" "$WORK/inferred.elisa"
    "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/inferred" "$WORK/inferred.o" "$ROOT/build/runtime/elisacore_runtime.o"
    "$WORK/inferred"
done

# The inferred layout is the one an explicit lifetime argument names, and it keeps
# the declared field defaults.
cat >"$WORK/explicit.elisa" <<'ELISA'
struct Index[@r]:
    names: darray[sview] @r = []
    count: usize = 5

def build[@input](extra: usize) -> usize can[Abort.Panic, Memory.Allocate]:
    slots: mutable darray[Index[input]] @input = [Index[input]{}]
    slots[0].count <- slots[0].count + extra
    slots[0].count + slots[0].names.count

def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    region scratch:
        inferred: Index = Index{names: ["a"]}
        return 0 if build[scratch](2) == 7 and inferred.count + inferred.names.count == 6 else 1
ELISA
for opt in -O0 -O2; do
    bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict "$opt" -emit obj -o "$WORK/explicit.o" "$WORK/explicit.elisa"
    "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/explicit" "$WORK/explicit.o" "$ROOT/build/runtime/elisacore_runtime.o"
    "$WORK/explicit"
done

# Inferring a layout never extends the lifetime of a borrowed field.
cat >"$WORK/escape.elisa" <<'ELISA'
struct Borrowed[@area]:
    body: view[i64] @area

def invalid() -> Borrowed can[Memory.Allocate, Abort.Panic]:
    region short:
        values: mutable darray[i64] = [7]
        return Borrowed{body: values[0:1]}

def main() -> i32:
    0
ELISA
if bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/escape.o" "$WORK/escape.elisa" >"$WORK/escape.log" 2>&1; then
    echo "an inferred borrowed field escaped its region" >&2
    exit 1
fi
grep -F 'include local region "short"' "$WORK/escape.log" >/dev/null || { cat "$WORK/escape.log" >&2; exit 1; }

echo "threaded region ownership smoke OK"
