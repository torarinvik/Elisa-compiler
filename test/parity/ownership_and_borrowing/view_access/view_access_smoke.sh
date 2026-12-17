#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `view[T]` only reads the elements it sees, so it is refused where a `mutable view[T]` is
# expected: in a typed local, an assignment, an argument, a returned value and a tuple's
# element. Both compilers refuse each line of test/parity/fixtures/view_access/refused.elisa
# in the same words and accept accepted.elisa beside it, where a slice of something writable
# is kept as a writable view and `mutable v: view[T]` takes one read-only view after another.
# They also accept accepted_generic.elisa, a view of a generic struct written with the
# callee's type parameter.
# Stage1 also refuses refused_in_second_branch.elisa: a conditional may give its second value.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/view_access"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/view-access.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "view access smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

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
    ! analyze "$name" "$compiler" || fail "$compiler accepted a read-only view where a writable one is expected ($name)"
    grep -v 'warning:' "$WORK/$name.$compiler.log" | grep -o "$name\.elisa:.*" | LC_ALL=C sort >"$WORK/$name.$compiler.errors" || true
    cmp -s "$WORK/$name.$compiler.errors" "$WORK/$name.expected" || {
        diff "$WORK/$name.expected" "$WORK/$name.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each read-only view in the expected words ($name)"
    }
}

for compiler in stage0 stage1; do
    expect_refusals refused "$compiler"
    for accepted in accepted accepted_generic; do
        analyze "$accepted" "$compiler" || {
            grep -v 'warning:' "$WORK/$accepted.$compiler.log" | head -n 20 >&2 || true
            fail "$compiler refused a view where what it allows is enough ($accepted)"
        }
    done
done
expect_refusals refused_in_second_branch stage1
echo "  both compilers refuse a read-only view where a writable one is expected, in the same words"
echo "  both compilers accept a writable view anywhere and a rebindable read-only one"
echo "  stage1 refuses a conditional whose second value is a read-only view"
echo "view access smoke OK"
