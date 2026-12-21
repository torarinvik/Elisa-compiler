#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A local declared as a collection takes a collection. Stage1 accepted a string, a slice of
# one, a number or a record there: `bytes: mutable darray[u8] = text[0:4]` compiled, and a
# push to it wrote into the string's storage. Both compilers refuse each declaration in
# test/parity/fixtures/declared_collections/refused.elisa at its name, in the same words
# (Elisa-core also spells a slice's bounds), and accept each one in accepted.elisa, which
# Stage1 builds and runs. The same holds the other way for a local declared as a string and
# given a view of elements, `text: sview = bytes[:]` (fixtures declared_text).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/declared-collections.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "declared collection types smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

mkdir -p "$WORK/declared_collections" "$WORK/declared_text"
cat >"$WORK/declared_collections/refused.expected" <<'TEXT'
refused.elisa:10:5-17: variable "from_grouped" expects darray[u8], got sview
refused.elisa:11:5-16: variable "from_number" expects darray[u8], got i64
refused.elisa:12:5-16: variable "from_record" expects darray[i64], got Pair
refused.elisa:13:5-20: variable "set_from_number" expects set[i64], got i64
refused.elisa:14:5-19: variable "dict_from_text" expects dict[sview, i64], got sview
refused.elisa:7:5-14: variable "from_text" expects darray[u8], got sview
refused.elisa:8:5-15: variable "from_slice" expects darray[u8], got sview
refused.elisa:9:5-14: variable "from_tail" expects darray[u8], got sview
TEXT
cat >"$WORK/declared_text/refused.expected" <<'TEXT'
refused.elisa:10:5-10: variable "maybe" expects sview?, got view[u8]
refused.elisa:5:5-15: variable "from_slice" expects sview, got view[u8]
refused.elisa:6:5-18: variable "from_writable" expects sview, got mutable view[u8]
refused.elisa:7:5-14: variable "from_view" expects sview, got view[u8]
refused.elisa:8:5-20: variable "from_view_slice" expects sview, got view[u8]
refused.elisa:9:5-15: variable "from_fixed" expects sview, got view[u8]
TEXT

# Runs COMPILER's analysis of the fixture NAME of the set SET, keeping what it prints.
analyze() {
    local set="$1" name="$2" compiler="$3" fixture="$ROOT/test/parity/fixtures/$1/$2.elisa"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit semantic "$fixture" >"$WORK/$set/$name.$compiler.log" 2>&1
    else
        "$STAGE1" -emit check "$fixture" >"$WORK/$set/$name.$compiler.log" 2>&1
    fi
}

for set in declared_collections declared_text; do
    for compiler in stage0 stage1; do
        ! analyze "$set" refused "$compiler" || fail "$compiler accepted every declaration of $set/refused.elisa"
        grep -v 'warning:' "$WORK/$set/refused.$compiler.log" | grep -o 'refused\.elisa:.*' | sed -E 's/got sview\[[^]]*\]/got sview/' | LC_ALL=C sort >"$WORK/$set/refused.$compiler.errors" || true
        cmp -s "$WORK/$set/refused.$compiler.errors" "$WORK/$set/refused.expected" || {
            diff "$WORK/$set/refused.expected" "$WORK/$set/refused.$compiler.errors" >&2 || true
            fail "$compiler does not refuse each declaration of $set in the expected words"
        }
        analyze "$set" accepted "$compiler" || {
            grep -v 'warning:' "$WORK/$set/accepted.$compiler.log" | head -n 20 >&2 || true
            fail "$compiler refused a declaration of $set/accepted.elisa"
        }
    done
    "$STAGE1" -O0 -emit exe -o "$WORK/$set/accepted" "$ROOT/test/parity/fixtures/$set/accepted.elisa" >"$WORK/$set/accepted.build.log" 2>&1 || fail "stage1 did not build $set/accepted.elisa"
    "$WORK/$set/accepted" || fail "the declarations of $set/accepted.elisa do not hold what they were given"
done

echo "declared collection types smoke OK"
