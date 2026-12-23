#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Elisa makes a view of an array, fixed-size or dynamic, only by slicing it. Giving the array
# itself, a reference to it or an array literal where a `view[T]` is expected is refused:
# as an argument and as the receiver of a method call (test/parity/fixtures/view_arguments/
# fixed_array_refused.elisa and dynamic_array_refused.elisa), kept in a typed local, an
# assignment, a returned value or a struct literal's field (view_destinations_refused.elisa),
# an array literal however its elements are written, `[]` included
# (literal_arrays_refused.elisa),
# and as an argument inside any expression that can hold a call
# (nested_expression_arrays_refused.elisa), also where the call names a generic function's
# type arguments (generic_type_arguments_refused.elisa). A view given where an array is
# expected is refused at each of the same places (views_for_arrays_refused.elisa): it owns
# none of the elements it sees. A `mutable view` is spelled so on either side, an expected one
# too (writable_views_refused.elisa). Both compilers must refuse each one in the same
# words. Slices of the same arrays are accepted, and the programs built from them run to the
# same result on both compilers (fixed_array_sliced.elisa, dynamic_array_sliced.elisa,
# view_destinations_sliced.elisa and nested_expression_arrays_sliced.elisa), as does a program
# that gives arrays for arrays and copies a view's elements into one
# (arrays_beside_views.elisa), and as do slices in a
# lambda's body and in set and dict literals, in a program that includes the standard library
# for its collections (nested_expression_arrays_sliced_with_std.elisa).
#
# A string view, a slice of a string and a string literal stand for a read-only `view[u8]`
# in both compilers, which pass the string's bytes and length as the view's
# (string_views_read.elisa runs to the same result). Both compilers refuse a string for a
# view of another element type and a `cstr` or `dstr` for any view, in the same words
# (string_views_refused.elisa). A `mutable view[u8]` may write the bytes it sees, so both
# refuse a string for one (string_views_writable_refused.elisa).
#
# The programs of fixed and dynamic arrays also hold a module with private functions of the same
# names, which the calls do not mean and which change neither answer.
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

# "both compilers VERB" for COMPILERS "stage0 stage1", else "COMPILER VERBs".
compilers_say() {
    if [[ "$1" == "stage0 stage1" ]]; then echo "both compilers $2"; else echo "$1 ${2}s"; fi
}

# The COMPILERS given (default both, "stage0 stage1") must refuse FIXTURE (a name in
# FIXTURES, without .elisa) with exactly the errors in $WORK/FIXTURE.expected. WHAT names
# the refused values in the messages.
expect_refusals() {
    local fixture="$1" what="$2" compilers="${3:-stage0 stage1}" compiler
    for compiler in $compilers; do
        compile_object "$compiler" "$FIXTURES/$fixture.elisa" "$WORK/$fixture.$compiler.o" "$WORK/$fixture.$compiler.log" &&
            fail "$compiler accepted $what"
        grep -v 'warning:' "$WORK/$fixture.$compiler.log" | grep -o "$fixture\.elisa:.*" | LC_ALL=C sort >"$WORK/$fixture.$compiler.errors" || true
        cmp -s "$WORK/$fixture.$compiler.errors" "$WORK/$fixture.expected" || {
            diff "$WORK/$fixture.expected" "$WORK/$fixture.$compiler.errors" >&2 || true
            fail "$compiler does not refuse $what in the expected words"
        }
    done
    echo "  $(compilers_say "$compilers" refuse) $what in the expected words"
}

# The COMPILERS given (default both, "stage0 stage1") must accept FIXTURE, and the program
# must return 28 when a runtime object is there to link it with. WHAT names the slices in the
# messages.
expect_sliced_run() {
    local fixture="$1" what="$2" compilers="${3:-stage0 stage1}" compiler status
    for compiler in $compilers; do
        compile_object "$compiler" "$FIXTURES/$fixture.elisa" "$WORK/$fixture.$compiler.o" "$WORK/$fixture.$compiler.log" || {
            cat "$WORK/$fixture.$compiler.log" >&2
            fail "$compiler refused $what"
        }
        if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
            "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/$fixture.$compiler" "$WORK/$fixture.$compiler.o" "$RUNTIME" || fail "$compiler: $fixture does not link"
            status=0
            "$WORK/$fixture.$compiler" || status=$?
            [[ "$status" == 28 ]] || fail "$compiler: $fixture returned $status, not 28"
        fi
    done
    [[ -x "$CLANG" && -f "$RUNTIME" ]] || echo "  no runtime object to link: $fixture was not run"
    echo "  $(compilers_say "$compilers" accept) $what"
}

# Both compilers must accept FIXTURE, a program that includes the standard library, and it must
# return EXPECTED when a runtime object is there to link it with. Stage0's object carries the
# library's runtime itself, so it links with the profiler hooks' fallbacks only, as the
# differential suite links it; Stage1's links with the runtime object. WHAT names the slices.
expect_sliced_run_with_std() {
    local fixture="$1" expected="$2" what="$3" compiler status
    for compiler in stage0 stage1; do
        compile_object "$compiler" "$FIXTURES/$fixture.elisa" "$WORK/$fixture.$compiler.o" "$WORK/$fixture.$compiler.log" || {
            cat "$WORK/$fixture.$compiler.log" >&2
            fail "$compiler refused $what"
        }
    done
    if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
        bash "$ROOT/scripts/write_profiler_hook_fallbacks.sh" >"$WORK/profiler_hooks.c"
        "$CLANG" -c -o "$WORK/profiler_hooks.o" "$WORK/profiler_hooks.c" || fail "the profiler hook fallbacks do not build"
        "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$fixture.stage0" "$WORK/$fixture.stage0.o" "$WORK/profiler_hooks.o" || fail "stage0: $fixture does not link"
        "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$fixture.stage1" "$WORK/$fixture.stage1.o" "$RUNTIME" || fail "stage1: $fixture does not link"
        for compiler in stage0 stage1; do
            status=0
            "$WORK/$fixture.$compiler" || status=$?
            [[ "$status" == "$expected" ]] || fail "$compiler: $fixture returned $status, not $expected"
        done
    else
        echo "  no runtime object to link: $fixture was not run"
    fi
    echo "  both compilers accept $what"
}

cat >"$WORK/literal_arrays_refused.expected" <<'TEXT'
literal_arrays_refused.elisa:14:11-12: empty list literal requires an expected array or darray type
literal_arrays_refused.elisa:17:11-12: argument 1 to "total" expects view[i64], got i64[2]
literal_arrays_refused.elisa:20:11-12: argument 1 to "total" expects view[i64], got i64[1]
TEXT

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
fixed_array_refused.elisa:85:14-15: field access requires struct type, got int[3]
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

cat >"$WORK/generic_type_arguments_refused.expected" <<'TEXT'
generic_type_arguments_refused.elisa:6:18-24: argument 1 to "counted" expects view[f32], got darray[f32]
TEXT
cat >"$WORK/view_destinations_refused.expected" <<'TEXT'
view_destinations_refused.elisa:24:5-11: variable "window" expects view[i64], got darray[i64]
view_destinations_refused.elisa:29:5-11: variable "window" expects mutable view[i64], got darray[i64]
view_destinations_refused.elisa:33:5-11: variable "window" expects view[i64], got int[2]
view_destinations_refused.elisa:38:5-11: variable "window" expects view[u32], got u32[2]
view_destinations_refused.elisa:44:5-11: cannot assign darray[i64] to mutable view[i64]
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

cat >"$WORK/nested_expression_arrays_refused.expected" <<'TEXT'
nested_expression_arrays_refused.elisa:23:12-16: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:26:54-58: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:31:19-23: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:39:34-38: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:43:55-59: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:47:34-38: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:50:54-58: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:54:23-27: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:57:12-16: argument 1 to "first" expects view[i64], got darray[i64]
nested_expression_arrays_refused.elisa:60:15-19: argument 1 to "first" expects view[i64], got darray[i64]
TEXT

cat >"$WORK/views_for_arrays_refused.expected" <<'TEXT'
views_for_arrays_refused.elisa:100:24-25: argument 1 to "Sums.total" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:103:20-21: argument 1 to "counted" expects darray[T], got view[i64]
views_for_arrays_refused.elisa:106:16-20: argument 1 to "counted_of" expects darray[T]&, got view[i64]
views_for_arrays_refused.elisa:109:25-26: argument 1 to "counted" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:112:25-29: argument 2 to "append_all" expects darray[i64]&, got view[i64]
views_for_arrays_refused.elisa:113:24-28: argument 2 to "append_all" expects darray[i64]&, got view[i64]
views_for_arrays_refused.elisa:116:12-17: argument 1 to "widest" expects darray[darray[u8]], got view[darray[u8]]
views_for_arrays_refused.elisa:119:11-17: argument 1 to "first" expects darray[i64], got view[f32]
views_for_arrays_refused.elisa:122:17-18: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:125:18-19: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:128:20-21: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:131:20-21: argument 1 to "first" expects darray[i64], got mutable view[i64]
views_for_arrays_refused.elisa:134:16-18: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:138:18-19: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:141:18-19: argument 1 to "first" expects darray[i64], got mutable view[i64]
views_for_arrays_refused.elisa:141:46-47: argument 1 to "first" expects darray[i64], got mutable view[i64]
views_for_arrays_refused.elisa:141:72-73: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:141:94-95: argument 1 to "first" expects darray[i64], got mutable view[i64]
views_for_arrays_refused.elisa:144:5-9: variable "part" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:148:5-11: variable "copied" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:152:5-13: variable "referred" expects darray[i64]&, got view[i64]
views_for_arrays_refused.elisa:156:5-9: variable "pair" expects i64[2], got view[i64]
views_for_arrays_refused.elisa:161:5-11: cannot assign view[i64] to darray[i64]
views_for_arrays_refused.elisa:162:5-11: cannot assign mutable view[i64] to darray[i64]
views_for_arrays_refused.elisa:166:5-11: return type expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:169:5-12: return type expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:173:9-15: return type expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:177:5-9: return type expects darray[darray[i64]], got view[darray[i64]]
views_for_arrays_refused.elisa:180:44-45: struct literal field "values" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:184:29-33: struct literal field "rows" expects darray[darray[i64]], got view[darray[i64]]
views_for_arrays_refused.elisa:60:18-19: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:64:11-15: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:68:11-15: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:71:21-22: argument 1 to "first_of" expects darray[i64]&, got view[i64]
views_for_arrays_refused.elisa:74:19-23: argument 1 to "first_changed" expects mutable darray[i64]&, got view[i64]
views_for_arrays_refused.elisa:77:15-19: argument 1 to "first_two" expects i64[2], got view[i64]
views_for_arrays_refused.elisa:80:19-23: argument 1 to "first" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:83:19-23: argument 1 to "first_or_none" expects darray[i64]?, got view[i64]
views_for_arrays_refused.elisa:86:11-12: argument 1 to "first" expects darray[i64], got stack view[i64]&
views_for_arrays_refused.elisa:90:26-27: argument 2 to "scaled" expects darray[i64], got view[i64]
views_for_arrays_refused.elisa:94:29-30: argument 2 to "scaled_by" expects darray[i64]&, got view[i64]
views_for_arrays_refused.elisa:97:9-10: struct "DynArrayView" has no field "first"
TEXT

cat >"$WORK/writable_views_refused.expected" <<'TEXT'
writable_views_refused.elisa:13:10-17: argument 1 to "poke" expects mutable view[i64], got darray[i64]
writable_views_refused.elisa:16:14-21: argument 1 to "poke_any" expects mutable view[T], got darray[i64]
writable_views_refused.elisa:17:19-26: argument 1 to "poke_any" expects mutable view[i64], got darray[i64]
writable_views_refused.elisa:21:19-26: argument 2 to "placed" expects view[i64], got darray[i64]
writable_views_refused.elisa:24:5-11: return type expects mutable view[i64], got mutable darray[i64]&
TEXT

cat >"$WORK/string_views_refused.expected" <<'TEXT'
string_views_refused.elisa:31:12-16: argument 1 to "widths" expects view[i64], got sview
string_views_refused.elisa:35:18-22: argument 1 to "Probe.spans" expects view[i64], got sview
string_views_refused.elisa:38:17-18: argument 1 to "widths" expects view[i64], got sview
string_views_refused.elisa:42:17-18: argument 1 to "widths" expects view[i64], got sview
string_views_refused.elisa:46:10-14: argument 1 to "size" expects view[T], got sview
string_views_refused.elisa:50:5-12: variable "numbers" expects view[i64], got sview
string_views_refused.elisa:54:5-12: variable "numbers" expects view[i64], got static u8&
string_views_refused.elisa:59:40-44: struct literal field "values" expects view[i64], got sview
string_views_refused.elisa:64:11-15: argument 1 to "first" expects view[u8], got cstr
string_views_refused.elisa:68:5-10: variable "bytes" expects view[u8], got cstr
string_views_refused.elisa:74:11-15: argument 1 to "first" expects view[u8], got darray[u8]
string_views_refused.elisa:79:5-10: variable "bytes" expects view[u8], got darray[u8]
TEXT


cat >"$WORK/view_element_mismatch.expected" <<'TEXT'
view_element_mismatch.elisa:5:17-22: argument 1 to "count_bytes" expects view[u8], got view[u16]
TEXT

expect_refusals view_element_mismatch "a view with a different element type"
expect_refusals fixed_array_refused "each fixed-size array given for a view"
expect_refusals literal_arrays_refused "each array literal given for a view, empty or of elements spelled by the view"
expect_sliced_run fixed_array_sliced "slices of a fixed-size array given for a view"
expect_refusals dynamic_array_refused "each dynamic array given for a view"
expect_sliced_run dynamic_array_sliced "slices of a dynamic array given for a view"
expect_refusals generic_type_arguments_refused "a dynamic array given for a view of a type parameter the call names"
expect_refusals view_destinations_refused "each array kept where a view is expected"
expect_sliced_run view_destinations_sliced "slices kept where a view is expected"
expect_refusals nested_expression_arrays_refused "each dynamic array given for a view inside an expression"
expect_sliced_run nested_expression_arrays_sliced "slices given for a view inside an expression"
expect_sliced_run_with_std nested_expression_arrays_sliced_with_std 6 "slices given for a view in a lambda and a set or dict literal"
expect_refusals views_for_arrays_refused "each view given for an array"
expect_refusals writable_views_refused "each array given for a mutable view"
expect_sliced_run arrays_beside_views "arrays given for arrays and views copied into them"
expect_refusals string_views_refused "each string given for a view other than a read-only view[u8]"
# Stage0 includes the slice bounds and diagnoses a missing method at
# the dot. Stage1 diagnoses the receiver as the first argument.
for compiler in stage0 stage1; do
    if [[ "$compiler" == stage0 ]]; then
        slice_type='sview[1, 3]'
        receiver_error='25:9-10: struct "StringView" has no field "poke"'
    else
        slice_type=sview
        receiver_error='25:5-9: argument 1 to "poke" expects mutable view[u8], got sview'
    fi
    cat >"$WORK/string_views_writable_refused.expected" <<TEXT
string_views_writable_refused.elisa:14:10-14: argument 1 to "poke" expects mutable view[u8], got sview
string_views_writable_refused.elisa:17:10-15: argument 1 to "poke" expects mutable view[u8], got static u8&
string_views_writable_refused.elisa:21:14-15: argument 1 to "poke" expects mutable view[u8], got $slice_type
string_views_writable_refused.elisa:$receiver_error
string_views_writable_refused.elisa:29:5-10: variable "bytes" expects mutable view[u8], got sview
string_views_writable_refused.elisa:34:36-40: struct literal field "bytes" expects mutable view[u8], got sview
TEXT
    expect_refusals string_views_writable_refused "each string given for a mutable view[u8]" "$compiler"
done
expect_sliced_run string_views_read "strings given for a read-only view[u8]"
echo "array view arguments smoke OK"
