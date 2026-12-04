#!/usr/bin/env bash
# A function whose view locals only borrow existing storage gets no region of its own,
# so it pays no arena_free on return; the case still runs alike on both compilers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-borrowed-view.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
CASE="$ROOT/test/differential/cases/views_and_references/borrowed_view_locals.elisa"
for compiler in "$STAGE0" "$STAGE1"; do
    "$compiler" -emit obj -O2 -o "$WORK/case.o" "$CASE" >"$WORK/compile.log" 2>&1 || { cat "$WORK/compile.log" >&2; exit 1; }
    clang $ELISA_LINK_EXE_FLAGS -o "$WORK/case" "$WORK/case.o" "${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}" >"$WORK/link.log" 2>&1 || { cat "$WORK/link.log" >&2; exit 1; }
    elisa_run_timeout 10 "$WORK/case" || { echo "borrowed_view_locals failed with $compiler" >&2; exit 1; }
done
"$STAGE1" -emit llvm -O0 -o "$WORK/case.ll" "$CASE" >"$WORK/compile.log" 2>&1 || { cat "$WORK/compile.log" >&2; exit 1; }
for function in add_slices sum_named sum_field; do
    awk -v name="@$function(" 'index($0, "define") == 1 && index($0, name) { inside = 1 } inside { print } inside && $0 == "}" { exit }' "$WORK/case.ll" >"$WORK/$function.ll"
    [ -s "$WORK/$function.ll" ] || { echo "$function was not emitted" >&2; exit 1; }
    if grep -q 'arena_free' "$WORK/$function.ll"; then
        echo "$function frees a region although its views only borrow" >&2
        exit 1
    fi
done
echo 'borrowed view locals need no region OK'
