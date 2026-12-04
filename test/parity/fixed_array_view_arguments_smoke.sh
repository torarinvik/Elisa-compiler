#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `view[T]` parameter takes a view, and Elisa makes a view of a fixed-size array only by
# slicing it. Passing the array itself, a reference to it or an array literal is refused, as
# an argument and as the receiver of a method call, and both compilers must refuse each one
# in the same words (test/parity/fixtures/view_arguments/fixed_array_refused.elisa). Slices
# of the same array are accepted, and the program built from them runs to the same result
# on both compilers (fixed_array_sliced.elisa).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/view_arguments"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fixed-array-view-arguments.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "fixed array view arguments smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Compile SOURCE to an object with COMPILER (stage0 or stage1), writing its diagnostics to LOG.
compile_object() {
    local compiler="$1" source="$2" object="$3" log="$4"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj -O0 -o "$object" "$source" >"$log" 2>&1
    else
        "$STAGE1" -emit obj -O0 -o "$object" "$source" >"$log" 2>&1
    fi
}

cat >"$WORK/refused.expected" <<'TEXT'
fixed_array_refused.elisa:20:11-15: argument 1 to "total" expects view[u32], got u32[2]
fixed_array_refused.elisa:24:11-15: argument 1 to "total" expects view[u32], got array[u32, 2]
fixed_array_refused.elisa:28:11-12: argument 1 to "total" expects view[u32], got stack mutable u32[2]&
fixed_array_refused.elisa:33:11-18: argument 1 to "total" expects view[u32], got u32[2]&
fixed_array_refused.elisa:36:11-15: argument 1 to "total" expects view[u32], got u32[2]
fixed_array_refused.elisa:39:11-15: argument 1 to "total" expects view[u32], got u32[2]
fixed_array_refused.elisa:39:25-26: argument 1 to "total" expects view[u32], got static u32[2]&
fixed_array_refused.elisa:42:11-12: argument 1 to "total" expects view[u32], got u32[2]
fixed_array_refused.elisa:42:35-36: argument 1 to "total" expects view[u32], got int[3]
fixed_array_refused.elisa:42:55-56: argument 1 to "floats" expects view[f32], got f64[2]
fixed_array_refused.elisa:46:11-15: argument 1 to "total" expects view[u32], got u32[2]
fixed_array_refused.elisa:50:19-23: argument 1 to "total" expects view[u32], got u32[2]
fixed_array_refused.elisa:54:20-24: argument 1 to "Probe.counted" expects view[u32], got u32[2]
fixed_array_refused.elisa:58:9-10: field access requires struct type, got u32[2]
fixed_array_refused.elisa:61:12-13: field access requires struct type, got u32[2]
fixed_array_refused.elisa:65:12-13: field access requires struct type, got u32[2]
fixed_array_refused.elisa:69:9-10: field access requires struct type, got array[u32, 2]
fixed_array_refused.elisa:72:14-15: field access requires struct type, got int[3]
fixed_array_refused.elisa:75:9-10: field access requires struct type, got u32[2]
TEXT

for compiler in stage0 stage1; do
    compile_object "$compiler" "$FIXTURES/fixed_array_refused.elisa" "$WORK/refused.$compiler.o" "$WORK/refused.$compiler.log" &&
        fail "$compiler accepted a fixed-size array for a view"
    grep -v 'warning:' "$WORK/refused.$compiler.log" | grep -o 'fixed_array_refused\.elisa:.*' | LC_ALL=C sort >"$WORK/refused.$compiler.errors" || true
    cmp -s "$WORK/refused.$compiler.errors" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each fixed-size array in the expected words"
    }
done
echo "  both compilers refuse each fixed-size array given for a view in the same words"

for compiler in stage0 stage1; do
    compile_object "$compiler" "$FIXTURES/fixed_array_sliced.elisa" "$WORK/sliced.$compiler.o" "$WORK/sliced.$compiler.log" || {
        cat "$WORK/sliced.$compiler.log" >&2
        fail "$compiler refused slices of a fixed-size array"
    }
    if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
        "$CLANG" -o "$WORK/sliced.$compiler" "$WORK/sliced.$compiler.o" "$RUNTIME" || fail "$compiler: the sliced program does not link"
        status=0
        "$WORK/sliced.$compiler" || status=$?
        [[ "$status" == 28 ]] || fail "$compiler: the sliced program returned $status, not 28"
    fi
done
[[ -x "$CLANG" && -f "$RUNTIME" ]] || echo "  no runtime object to link: the sliced program was not run"
echo "  both compilers accept slices of a fixed-size array"
echo "fixed array view arguments smoke OK"
