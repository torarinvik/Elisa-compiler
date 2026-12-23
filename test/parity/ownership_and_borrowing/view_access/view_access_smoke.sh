#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `view[T]` only reads the elements it sees, so it is refused where a `mutable view[T]` is
# expected: in a typed local, an assignment, an argument, a returned value and a tuple's
# element. Both compilers refuse each line of test/parity/fixtures/view_access/refused.elisa
# in the same words and accept accepted.elisa beside it, where a slice of something writable
# is kept as a writable view and `mutable v: view[T]` takes one read-only view after another.
# They also accept accepted_generic.elisa, a view of a generic struct written with the
# callee's type parameter.
# A name that a loop header declares is mutable without the keyword: loop_headers.elisa hands
# such names on to be written, and returns 0 when each write arrived. A view or a reference
# such a name holds, and a captured name, keep the access they have: loop_headers_refused.elisa.
# A name that is not declared `mutable` keeps its value: names_refused.elisa hands some to
# functions that write to them, by reference and through a view. names_accepted.elisa declares
# them, and returns 0 when each write arrived.
# Stage1 also refuses refused_in_second_branch.elisa: a conditional may give its second value.
# It names the reference in reference_methods_refused.elisa, where Stage0 finds no method.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/view_access"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/view-access.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "view access smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link the program with"

cat >"$WORK/refused.expected" <<'TEXT'
refused.elisa:100:10-15: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused.elisa:101:18-19: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused.elisa:102:16-17: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused.elisa:103:18-20: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused.elisa:104:19-24: argument 1 to "fill_any" expects mutable view[i64], got view[i64]
refused.elisa:105:14-19: argument 1 to "fill_any" expects mutable view[i64], got view[i64]
refused.elisa:109:5-11: return type expects mutable view[i64], got view[i64]
refused.elisa:112:5-10: return type expects mutable view[i64], got view[i64]
refused.elisa:115:5-7: return type expects mutable view[i64] | Missing, got view[i64]
refused.elisa:120:5-7: return type expects mutable view[i64], got view[i64]
refused.elisa:124:12-14: return type expects mutable view[i64], got view[i64]
refused.elisa:129:11-12: tuple element 2 (part) expects mutable view[i64], got view[i64]
refused.elisa:132:60-61: tuple element 2 (part) expects mutable view[i64], got view[i64]
refused.elisa:136:5-7: return type expects mutable view[T], got view[T]
refused.elisa:139:5-6: variable "v" expects mutable view[T], got view[T]
refused.elisa:140:5-6: cannot assign view[T] to mutable view[T]
refused.elisa:147:5-14: variable "of_result" expects mutable view[i64], got view[i64]
refused.elisa:149:5-12: variable "of_name" expects mutable view[i64], got view[i64]
refused.elisa:151:5-15: variable "of_literal" expects mutable view[i64], got view[i64]
refused.elisa:152:24-25: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused.elisa:157:5-12: variable "of_half" expects mutable view[i64], got view[i64]
refused.elisa:158:5-13: variable "of_split" expects mutable view[i64], got view[i64]
refused.elisa:164:20-25: struct literal field "buffer" expects mutable view[i64], got view[i64]
refused.elisa:35:5-6: variable "v" expects mutable view[i64], got view[i64]
refused.elisa:39:5-17: variable "of_reference" expects mutable view[i64], got view[i64]
refused.elisa:40:5-17: variable "of_parameter" expects mutable view[i64], got view[i64]
refused.elisa:41:5-12: variable "of_view" expects mutable view[i64], got view[i64]
refused.elisa:42:5-18: variable "of_view_slice" expects mutable view[i64], got view[i64]
refused.elisa:43:5-22: variable "of_view_reference" expects mutable view[i64], got view[i64]&
refused.elisa:44:5-14: variable "of_method" expects mutable view[i64], got view[i64]
refused.elisa:45:5-14: variable "of_result" expects mutable view[i64], got view[i64]
refused.elisa:46:5-19: variable "of_parentheses" expects mutable view[i64], got view[i64]
refused.elisa:53:5-13: variable "of_fixed" expects mutable view[i64], got view[i64]
refused.elisa:54:5-15: variable "of_literal" expects mutable view[i64], got view[i64]
refused.elisa:55:5-12: variable "of_part" expects mutable view[i64], got view[i64]
refused.elisa:56:5-18: variable "of_rebindable" expects mutable view[i64], got view[i64]
refused.elisa:59:5-13: variable "of_field" expects mutable view[i64], got view[i64]
refused.elisa:60:5-21: variable "of_mutable_field" expects mutable view[i64], got view[i64]
refused.elisa:61:5-19: variable "of_array_field" expects mutable view[i64], got view[i64]
refused.elisa:62:5-21: variable "of_generic_field" expects mutable view[i64], got view[i64]
refused.elisa:63:5-15: variable "of_element" expects mutable view[i64], got view[i64]
refused.elisa:65:9-16: variable "of_item" expects mutable view[i64], got view[i64]
refused.elisa:68:5-9: variable "both" expects mutable view[i64], got view[i64]
refused.elisa:69:5-10: variable "first" expects mutable view[i64], got view[i64]
refused.elisa:70:5-13: variable "of_block" expects mutable view[i64], got view[i64]
refused.elisa:73:5-13: variable "of_match" expects mutable view[i64], got view[i64]
refused.elisa:78:5-16: variable "of_optional" expects mutable view[i64], got view[i64]
refused.elisa:79:5-11: variable "of_try" expects mutable view[i64], got view[i64]
refused.elisa:81:9-17: variable "of_found" expects mutable view[i64], got view[i64]
refused.elisa:83:9-19: variable "of_present" expects mutable view[i64], got view[i64]
refused.elisa:88:5-6: cannot assign view[i64] to mutable view[i64]
refused.elisa:89:5-6: cannot assign view[i64] to mutable view[i64]
refused.elisa:90:5-6: cannot assign view[i64] to mutable view[i64]
refused.elisa:91:5-6: cannot assign view[i64] to mutable view[i64]
refused.elisa:92:5-6: cannot assign view[i64] to mutable view[i64]
refused.elisa:94:22-23: tuple element 2 (v) expects mutable view[i64], got view[i64]
refused.elisa:98:15-16: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused.elisa:99:12-13: argument 1 to "fill" expects mutable view[i64], got view[i64]
TEXT
cat >"$WORK/refused_in_second_branch.expected" <<'TEXT'
refused_in_second_branch.elisa:10:18-20: argument 1 to "fill" expects mutable view[i64], got view[i64]
refused_in_second_branch.elisa:13:5-7: return type expects mutable view[i64], got view[i64]
refused_in_second_branch.elisa:8:5-6: variable "v" expects mutable view[i64], got view[i64]
refused_in_second_branch.elisa:9:5-6: cannot assign view[i64] to mutable view[i64]
TEXT

cat >"$WORK/loop_headers_refused.expected" <<'TEXT'
loop_headers_refused.elisa:10:28-33: argument 1 to "write_first" expects mutable view[i64], got view[i64]
loop_headers_refused.elisa:14:32-33: argument 1 to "write_first" expects mutable view[i64], got view[i64]
loop_headers_refused.elisa:20:32-33: argument 1 to "write_first" expects mutable view[i64], got view[i64]
loop_headers_refused.elisa:27:32-33: argument 1 to "write_first" expects mutable view[i64], got view[i64]
loop_headers_refused.elisa:33:33-34: argument 1 to "write_first" expects mutable view[i64], got view[i64]
loop_headers_refused.elisa:39:29-30: argument 1 to "write_first" expects mutable view[i64], got view[i64]
loop_headers_refused.elisa:9:34-35: argument 1 to "write_first" expects mutable view[i64], got view[i64]
TEXT

cat >"$WORK/reference_methods_refused.expected" <<'TEXT'
reference_methods_refused.elisa:9:5-12: argument 1 to "raise_count" expects mutable Counter&, got Counter&
reference_methods_refused.elisa:9:5-12: note: use mutable Counter& here if the callee should be allowed to write through it
TEXT
cat >"$WORK/names_refused.expected" <<'TEXT'
names_refused.elisa:22:12-13: argument 1 to "append" expects mutable darray[i64]&, got stack darray[i64]&
names_refused.elisa:22:12-13: note: use mutable darray[i64]& here if the callee should be allowed to write through it
names_refused.elisa:23:12-19: argument 1 to "append" expects mutable darray[i64]&, got darray[i64]
names_refused.elisa:24:5-12: argument 1 to "append" expects mutable darray[i64]&, got stack darray[i64]&
names_refused.elisa:24:5-12: note: use mutable darray[i64]& here if the callee should be allowed to write through it
names_refused.elisa:25:17-18: argument 1 to "raise_count" expects mutable Counter&, got stack Counter&
names_refused.elisa:25:17-18: note: use mutable Counter& here if the callee should be allowed to write through it
names_refused.elisa:26:5-12: argument 1 to "raise_count" expects mutable Counter&, got stack Counter&
names_refused.elisa:26:5-12: note: use mutable Counter& here if the callee should be allowed to write through it
names_refused.elisa:27:26-27: argument 1 to "raise_count" expects mutable Counter&, got stack Counter&
names_refused.elisa:27:26-27: note: use mutable Counter& here if the callee should be allowed to write through it
names_refused.elisa:31:17-18: argument 1 to "raise_count" expects mutable Counter&, got stack Counter&
names_refused.elisa:31:17-18: note: use mutable Counter& here if the callee should be allowed to write through it
names_refused.elisa:36:21-22: argument 1 to "raise_count" expects mutable Counter&, got stack Counter&
names_refused.elisa:36:21-22: note: use mutable Counter& here if the callee should be allowed to write through it
names_refused.elisa:40:27-28: argument 1 to "put_first" expects mutable view[i64], got view[i64]
names_refused.elisa:41:19-20: argument 1 to "put_first" expects mutable view[i64], got view[i64]
names_refused.elisa:46:21-22: argument 1 to "raise_count" expects mutable Counter&, got static Counter&
names_refused.elisa:46:21-22: note: use mutable Counter& here if the callee should be allowed to write through it
names_refused.elisa:53:15-22: argument 1 to "append_to" expects mutable darray[i64]&, got darray[i64]
names_refused.elisa:54:20-27: argument 1 to "append_to" expects mutable darray[i64]&, got darray[i64]
TEXT

# Runs COMPILER's analysis of the fixture NAME, keeping what it prints in NAME.COMPILER.log.
analyze() {
    local name="$1" compiler="$2"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit semantic "$FIXTURES/$name.elisa" >"$WORK/$name.$compiler.log" 2>&1
    else
        "$STAGE1" -emit check "$FIXTURES/$name.elisa" >"$WORK/$name.$compiler.log" 2>&1
    fi
}

# Fails unless COMPILER refuses the fixture NAME with exactly the lines of NAME.expected.
expect_refusals() {
    local name="$1" compiler="$2"
    ! analyze "$name" "$compiler" || fail "$compiler accepted a write to something read-only ($name)"
    grep -v 'warning:' "$WORK/$name.$compiler.log" | grep -o "$name\.elisa:.*" | LC_ALL=C sort >"$WORK/$name.$compiler.errors" || true
    cmp -s "$WORK/$name.$compiler.errors" "$WORK/$name.expected" || {
        diff "$WORK/$name.expected" "$WORK/$name.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each read-only view in the expected words ($name)"
    }
}

for compiler in stage0 stage1; do
    expect_refusals refused "$compiler"
    expect_refusals loop_headers_refused "$compiler"
    expect_refusals names_refused "$compiler"
    for accepted in accepted accepted_generic loop_headers names_accepted; do
        analyze "$accepted" "$compiler" || {
            grep -v 'warning:' "$WORK/$accepted.$compiler.log" | head -n 20 >&2 || true
            fail "$compiler refused a view where what it allows is enough ($accepted)"
        }
    done
done
expect_refusals refused_in_second_branch stage1
expect_refusals reference_methods_refused stage1

for name in loop_headers names_accepted; do
    for optimization in -O0 -O2; do
        program="$WORK/$name"
        "$STAGE1" -emit obj "$optimization" -o "$program.o" "$FIXTURES/$name.elisa" >"$program.log" 2>&1 || {
            cat "$program.log" >&2
            fail "$name.elisa does not compile at $optimization"
        }
        # shellcheck disable=SC2086  # several flags, or none
        "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$program" "$program.o" "$RUNTIME" || fail "$name.elisa does not link at $optimization"
        status=0
        "$program" || status=$?
        [[ "$status" == 0 ]] || fail "$name.elisa at $optimization returned $status, not 0"
    done
done
echo "  both compilers refuse a read-only view where a writable one is expected, in the same words"
echo "  both compilers accept a writable view anywhere and a rebindable read-only one"
echo "  stage1 refuses a conditional whose second value is a read-only view"
echo "  a name declared by a loop header can be handed on to be written"
echo "  both compilers refuse to write to a name that is not mutable, in the same words"
echo "view access smoke OK"
