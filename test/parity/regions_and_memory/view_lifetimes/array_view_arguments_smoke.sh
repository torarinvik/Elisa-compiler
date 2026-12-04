#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Elisa makes a view of an array, fixed-size or dynamic, only by slicing it. Giving the array
# itself, a reference to it or an array literal where a `view[T]` is expected is refused:
# as an argument and as the receiver of a method call (test/parity/fixtures/view_arguments/
# fixed_array_refused.elisa and dynamic_array_refused.elisa), and kept in a typed local, an
# assignment, a returned value or a struct literal's field (view_destinations_refused.elisa).
# Both compilers must refuse each one in the same words. Slices of the same arrays are
# accepted, and the programs built from them run to the same result on both compilers
# (fixed_array_sliced.elisa, dynamic_array_sliced.elisa and view_destinations_sliced.elisa).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/view_arguments"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/array-view-arguments.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "array view arguments smoke FAIL: $1" >&2; exit 1; }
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

# Both compilers must refuse FIXTURE (a name in FIXTURES, without .elisa) with exactly the
# errors in $WORK/FIXTURE.expected. WHAT names the refused values in the messages.
expect_refusals() {
    local fixture="$1" what="$2" compiler
    for compiler in stage0 stage1; do
        compile_object "$compiler" "$FIXTURES/$fixture.elisa" "$WORK/$fixture.$compiler.o" "$WORK/$fixture.$compiler.log" &&
            fail "$compiler accepted $what"
        grep -v 'warning:' "$WORK/$fixture.$compiler.log" | grep -o "$fixture\.elisa:.*" | LC_ALL=C sort >"$WORK/$fixture.$compiler.errors" || true
        cmp -s "$WORK/$fixture.$compiler.errors" "$WORK/$fixture.expected" || {
            diff "$WORK/$fixture.expected" "$WORK/$fixture.$compiler.errors" >&2 || true
            fail "$compiler does not refuse $what in the expected words"
        }
    done
    echo "  both compilers refuse $what in the same words"
}

# Both compilers must accept FIXTURE, and the program must return 28 when a runtime object is
# there to link it with. WHAT names the slices in the messages.
expect_sliced_run() {
    local fixture="$1" what="$2" compiler status
    for compiler in stage0 stage1; do
        compile_object "$compiler" "$FIXTURES/$fixture.elisa" "$WORK/$fixture.$compiler.o" "$WORK/$fixture.$compiler.log" || {
            cat "$WORK/$fixture.$compiler.log" >&2
            fail "$compiler refused $what"
        }
        if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
            "$CLANG" -o "$WORK/$fixture.$compiler" "$WORK/$fixture.$compiler.o" "$RUNTIME" || fail "$compiler: $fixture does not link"
            status=0
            "$WORK/$fixture.$compiler" || status=$?
            [[ "$status" == 28 ]] || fail "$compiler: $fixture returned $status, not 28"
        fi
    done
    [[ -x "$CLANG" && -f "$RUNTIME" ]] || echo "  no runtime object to link: $fixture was not run"
    echo "  both compilers accept $what"
}

cat >"$WORK/fixed_array_refused.expected" <<'TEXT'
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
fixed_array_refused.elisa:78:11-15: argument 1 to "total" expects view[u32], got mutable u32[2]&
TEXT

cat >"$WORK/dynamic_array_refused.expected" <<'TEXT'
dynamic_array_refused.elisa:21:11-17: argument 1 to "first" expects view[i64], got darray[i64]
dynamic_array_refused.elisa:25:11-17: argument 1 to "first" expects view[i64], got darray[i64]
dynamic_array_refused.elisa:28:11-17: argument 1 to "first" expects view[i64], got darray[i64]&
dynamic_array_refused.elisa:31:11-17: argument 1 to "first" expects view[i64], got mutable darray[i64]&
dynamic_array_refused.elisa:35:11-12: argument 1 to "first" expects view[i64], got stack darray[i64]&
dynamic_array_refused.elisa:38:17-18: argument 1 to "first" expects view[i64], got darray[i64]
dynamic_array_refused.elisa:41:15-16: argument 1 to "first" expects view[i64], got darray[i64]
dynamic_array_refused.elisa:45:20-26: argument 1 to "Probe.counted" expects view[i64], got darray[i64]
dynamic_array_refused.elisa:49:11-12: struct "DynArray" has no field "first"
dynamic_array_refused.elisa:52:11-12: struct "DynArray" has no field "first"
TEXT

cat >"$WORK/view_destinations_refused.expected" <<'TEXT'
view_destinations_refused.elisa:24:5-11: variable "window" expects view[i64], got darray[i64]
view_destinations_refused.elisa:29:5-11: variable "window" expects view[i64], got darray[i64]
view_destinations_refused.elisa:33:5-11: variable "window" expects view[i64], got int[2]
view_destinations_refused.elisa:38:5-11: variable "window" expects view[u32], got u32[2]
view_destinations_refused.elisa:44:5-11: cannot assign darray[i64] to view[i64]
view_destinations_refused.elisa:48:5-11: return type expects view[i64], got darray[i64]&
view_destinations_refused.elisa:51:5-11: return type expects view[i64], got darray[i64]&
view_destinations_refused.elisa:54:5-11: return type expects view[i64], got mutable darray[i64]&
view_destinations_refused.elisa:57:5-11: return type expects view[i64], got darray[i64]
view_destinations_refused.elisa:60:5-9: return type expects view[i64], got darray[i64]
view_destinations_refused.elisa:63:5-11: return type expects view[i64], got darray[i64]&
view_destinations_refused.elisa:66:5-9: return type expects view[u32], got u32[2]&
view_destinations_refused.elisa:70:37-43: struct literal field "values" expects view[i64], got darray[i64]
view_destinations_refused.elisa:74:37-43: struct literal field "values" expects view[i64], got darray[i64]&
view_destinations_refused.elisa:78:41-42: struct literal field "values" expects view[i64], got darray[i64]
view_destinations_refused.elisa:83:37-38: struct literal field "values" expects view[i64], got stack darray[i64]&
view_destinations_refused.elisa:87:50-56: struct literal field "values" expects view[i64], got darray[i64]&
view_destinations_refused.elisa:92:33-37: struct literal field "values" expects view[u32], got u32[2]
TEXT

expect_refusals fixed_array_refused "each fixed-size array given for a view"
expect_sliced_run fixed_array_sliced "slices of a fixed-size array given for a view"
expect_refusals dynamic_array_refused "each dynamic array given for a view"
expect_sliced_run dynamic_array_sliced "slices of a dynamic array given for a view"
expect_refusals view_destinations_refused "each array kept where a view is expected"
expect_sliced_run view_destinations_sliced "slices kept where a view is expected"
echo "array view arguments smoke OK"
