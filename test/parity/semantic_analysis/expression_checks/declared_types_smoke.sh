#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A value has the type of the place it is given for. Stage1 compared a struct or an enum by its
# bare name, and never looked at what a reference refers to: `total(&order)` ran the `total` of
# another module on an `Orders::Item` as if it were its own `Item`. Both compilers refuse each
# line of `refuse` in test/parity/fixtures/declared_types/refused.elisa, in the same words
# (Elisa-core also says where a reference points, `stack Item&`), and accept accepted.elisa,
# which Stage1 builds and runs. Where only code generation knows the type, as in
# refused_elements.elisa, Stage1 declines each function instead of building it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/declared_types"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/declared-types.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "declared types smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

cat >"$WORK/refused.expected" <<'TEXT'
45:18-19: struct "Orders.Item" has no field "total"
63:5-10: return type expects Parcels.Item&, got Orders.Item&
72:5-10: variable "named" expects Parcels.Item, got Orders.Item
73:5-8: cannot assign Orders.Item to Parcels.Item
74:18-23: darray push expects Parcels.Item, got Orders.Item
75:31-36: struct literal field "item" expects Parcels.Item, got Orders.Item
76:24-25: argument 1 to "Parcels.heavy" expects Parcels.Item&, got Orders.Item&
77:22-27: argument 1 to "Parcels.sum" expects Parcels.Item&, got Orders.Item
78:14-15: struct "Orders.Item" has no field "heavy"
79:17-18: argument 1 to "longest" expects i64&, got u8&
80:15-16: argument 1 to "first" expects Pair[i64]&, got Pair[f64]&
81:16-17: argument 1 to "all_of" expects darray[Parcels.Item]&, got darray[Orders.Item]&
82:27-28: argument 1 to "Parcels.of_state" expects Parcels.State&, got Orders.State&
83:15-20: argument 1 to "maybe" expects Parcels.Item?, got Orders.Item
84:18-24: argument 1 to "measured" expects fn(Parcels.Item&) -> bool, got fn(Orders.Item&) -> i64
TEXT

# Runs COMPILER's analysis of the fixture NAME, keeping what it prints.
analyze() {
    local name="$1" compiler="$2" fixture="$FIXTURES/$1.elisa"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit semantic "$fixture" >"$WORK/$name.$compiler.log" 2>&1
    else
        "$STAGE1" -emit check "$fixture" >"$WORK/$name.$compiler.log" 2>&1
    fi
}

for compiler in stage0 stage1; do
    ! analyze refused "$compiler" || fail "$compiler accepted every value of refused.elisa"
    grep -v 'warning:' "$WORK/refused.$compiler.log" | sed -nE 's/.*refused\.elisa:([0-9]+:[0-9]+-[0-9]+: )/\1/p' | sed 's/got stack /got /' | LC_ALL=C sort -t: -k1,1n >"$WORK/refused.$compiler.errors" || true
    cmp -s "$WORK/refused.$compiler.errors" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each value in the expected words"
    }
    analyze accepted "$compiler" || {
        grep -v 'warning:' "$WORK/accepted.$compiler.log" | head -n 20 >&2 || true
        fail "$compiler refused a value of accepted.elisa"
    }
done
"$STAGE1" -O0 -emit exe -o "$WORK/accepted" "$FIXTURES/accepted.elisa" >"$WORK/accepted.build.log" 2>&1 || fail "stage1 did not build accepted.elisa"
"$WORK/accepted" || fail "a call of accepted.elisa ran another function than the one it names (exit $?)"

! "$STAGE1" -O0 -emit obj -o "$WORK/elements.o" "$FIXTURES/refused_elements.elisa" >"$WORK/elements.log" 2>&1 || fail "stage1 built refused_elements.elisa"
for function in of_loop of_comprehension of_dictionary of_generic; do
    grep -q "$function@[0-9]* (this value has another type than the place it is given for)" "$WORK/elements.log" || {
        grep -v 'warning:' "$WORK/elements.log" | head -n 5 >&2 || true
        fail "stage1 did not refuse the value in $function"
    }
done

echo "declared types smoke OK"
