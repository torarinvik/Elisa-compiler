#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An assignment gives a place a value its type takes, or it is refused: at the element, for a
# parallel assignment between names, and at the place assigned to otherwise. Both compilers
# refuse each assignment in test/parity/fixtures/assignment_types/refused.elisa, a swap of two
# names, of two error unions, fields, elements and tuples taken apart among them, in the same
# words, and accept each one in accepted.elisa beside it. The accepted ones that run are in the
# differential (test/differential/cases/block_expressions/assigned_values_of_fitting_types.elisa).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/assignment_types"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/assignment-types.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "assignment types smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

cat >"$WORK/refused.expected" <<'TEXT'
refused.elisa:101:12-17: cannot assign sview to i64
refused.elisa:101:19-24: cannot assign i64 to sview
refused.elisa:106:21-24: tuple element 1 (count) expects i64, got static u8&
refused.elisa:106:26-27: tuple element 2 (label) expects sview, got int
refused.elisa:107:21-25: tuple element 1 (count) expects i64, got null
refused.elisa:107:27-30: tuple element 2 (label) expects sview, got char
refused.elisa:108:24-27: tuple element 2 (label) expects sview, got f64
refused.elisa:109:27-28: tuple element 1 (label) expects sview, got i64
refused.elisa:109:38-40: tuple element 2 (count) expects i64, got bool
refused.elisa:110:5-10: cannot assign i64 to sview
refused.elisa:111:5-10: cannot assign i64 | Missing to i64
refused.elisa:116:21-24: tuple element 1 (label) expects sview, got i64
refused.elisa:116:53-54: tuple element 2 (count) expects i64, got i64 | Missing
refused.elisa:121:5-10: cannot assign i64? to i64
refused.elisa:122:21-26: tuple element 1 (count) expects i64, got i64?
refused.elisa:122:28-33: tuple element 2 (label) expects sview, got i64?
refused.elisa:126:5-10: cannot assign sview to i64
refused.elisa:127:21-26: tuple element 1 (count) expects i64, got sview
refused.elisa:127:28-33: tuple element 2 (other) expects sview, got mutable i64&
refused.elisa:134:13-18: tuple element 1 (count) expects i64, got sview
refused.elisa:134:20-25: tuple element 2 (label) expects sview, got i64
refused.elisa:140:13-18: tuple element 1 (count) expects i64, got sview
refused.elisa:140:20-25: tuple element 2 (label) expects sview, got i64
refused.elisa:143:5-10: cannot assign i64 to sview
refused.elisa:146:16-21: tuple element 2 (label) expects sview, got i64
refused.elisa:146:9-14: tuple element 1 (count) expects i64, got sview
refused.elisa:156:5-9: cannot assign darray[i64]& to darray[i64]
refused.elisa:157:5-9: cannot assign mutable sview& to sview
refused.elisa:158:5-9: cannot assign int to cstr
refused.elisa:159:20-25: tuple element 1 (name) expects sview, got mutable sview&
refused.elisa:163:5-10: cannot assign mutable darray[i64]& to darray[i64]
refused.elisa:164:5-8: cannot assign mutable Shapes.Box& to Shapes.Box
refused.elisa:178:5-11: cannot assign i64 to i64&
refused.elisa:179:5-11: cannot assign i64 to i64&
refused.elisa:180:5-11: cannot assign Shapes.Box to Shapes.Box&
refused.elisa:181:5-11: cannot assign darray[i64] to darray[i64]&
refused.elisa:182:5-11: cannot assign int[2] to i64[2]&
refused.elisa:183:5-11: cannot assign i64 to i64&?
refused.elisa:184:5-11: cannot assign i64 to mutable i64&
refused.elisa:190:5-11: cannot assign view[i64] to mutable view[i64]
refused.elisa:42:20-25: tuple element 1 (left) expects i64, got sview
refused.elisa:42:27-31: tuple element 2 (right) expects sview, got i64
refused.elisa:47:20-25: tuple element 1 (left) expects i64 | Missing, got i64 | Broken
refused.elisa:47:27-31: tuple element 2 (right) expects i64 | Broken, got i64 | Missing
refused.elisa:48:5-9: cannot assign i64 | Broken to i64 | Missing
refused.elisa:54:28-33: tuple element 1 (count) expects i64, got bool
refused.elisa:54:35-40: tuple element 2 (ready) expects bool, got sview
refused.elisa:54:42-47: tuple element 3 (label) expects sview, got i64
refused.elisa:60:20-23: tuple element 1 (amount) expects i64, got Shapes.Box
refused.elisa:60:25-31: tuple element 2 (box) expects Shapes.Box, got i64
refused.elisa:61:18-22: tuple element 1 (box) expects Shapes.Box, got Shapes.Kind
refused.elisa:61:24-27: tuple element 2 (kind) expects Shapes.Kind, got Shapes.Box
refused.elisa:62:5-8: cannot assign Shapes.Kind to Shapes.Box
refused.elisa:63:5-9: cannot assign i64 to Shapes.Kind
refused.elisa:67:11-12: cannot assign i64 to darray[i64]
refused.elisa:67:19-24: cannot assign darray[i64] to i64
refused.elisa:68:11-12: cannot assign sview to i64
refused.elisa:68:25-26: cannot assign i64 to sview
refused.elisa:69:5-11: cannot assign sview to i64
refused.elisa:70:5-11: cannot assign (count: i64, text: sview) to darray[i64]
refused.elisa:71:24-25: tuple element 2 (text) expects sview, got int
refused.elisa:72:5-11: cannot assign i64 | Broken to i64 | Missing
refused.elisa:73:5-11: cannot assign sview to i64?
refused.elisa:74:5-11: cannot assign darray[i64] to i64[3]
refused.elisa:75:5-10: cannot assign i64 | Missing to i64
refused.elisa:79:11-12: cannot assign sview to i64
refused.elisa:79:16-21: cannot assign i64 to sview
refused.elisa:80:5-11: cannot assign sview to i64
refused.elisa:81:5-10: cannot assign sview to Shapes.Box
refused.elisa:82:5-10: cannot assign sview to i64
refused.elisa:83:5-10: cannot assign i64 to sview
refused.elisa:89:12-17: cannot assign sview to i64
refused.elisa:89:5-10: cannot assign i64 to sview
refused.elisa:90:22-27: tuple element 1 (count) expects i64, got sview
refused.elisa:90:29-34: tuple element 2 (label) expects sview, got i64
refused.elisa:91:22-27: tuple element 1 (count) expects i64, got sview
refused.elisa:91:29-34: tuple element 2 (label) expects sview, got i64
refused.elisa:91:59-60: tuple element 2 (label) expects sview, got int
refused.elisa:92:28-33: tuple expects 3 elements, got 2
refused.elisa:93:5-10: tuple destructuring expects 2 bindings, got 3
refused.elisa:94:5-10: tuple destructuring requires a tuple value, got i64
refused.elisa:95:5-10: cannot assign (_0: i64, _1: i64) to i64
refused.elisa:96:5-10: cannot assign (count: i64, text: sview) to i64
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

for compiler in stage0 stage1; do
    ! analyze refused "$compiler" || fail "$compiler accepted an assignment of a value that its place does not take"
    grep -v 'warning:' "$WORK/refused.$compiler.log" | grep -o 'refused\.elisa:.*' | LC_ALL=C sort >"$WORK/refused.$compiler.errors" || true
    cmp -s "$WORK/refused.$compiler.errors" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each assignment in the expected words"
    }
    analyze accepted "$compiler" || {
        grep -v 'warning:' "$WORK/accepted.$compiler.log" | head -n 20 >&2 || true
        fail "$compiler refused an assignment of a value that its place takes"
    }
done
echo "  both compilers refuse each assignment of a value its place does not take, in the same words"
echo "  both compilers accept each assignment of a value that fits though it is written differently"
echo "assignment types smoke OK"
