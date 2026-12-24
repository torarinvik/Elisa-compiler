#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A value has the type of the place it is given for. Stage1 compared a struct or an enum by its
# bare name, and never looked at what a reference refers to: `total(&order)` ran the `total` of
# another module on an `Orders::Item` as if it were its own `Item`. Both compilers refuse each
# line of `refuse` in test/parity/fixtures/declared_types/refused.elisa, in the same words
# (Elisa-core also says where a reference points, `stack Item&`), and those of
# refused_addresses.elisa, refused_forms.elisa and refused_items.elisa, and accept each accepted*.elisa, which Stage1 builds and runs. Where
# only code generation knows the type, as in refused_elements.elisa, Stage1 declines each function
# instead of building it.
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
cat >"$WORK/refused_addresses.expected" <<'TEXT'
4:5-11: return type expects i64&, got i64
7:5-11: return type expects i8&, got i8
10:5-10: return type expects u8&, got u8
13:5-10: return type expects u8&, got u8
TEXT
# An enum, a const enum or an error is no number, truth value or string: its tag was read as one.
cat >"$WORK/refused_enums.expected" <<'TEXT'
22:14-15: argument 1 to "take" expects i64, got High
24:15-16: argument 1 to "take" expects i64, got Color
26:16-17: argument 1 to "truth" expects bool, got Color
30:24-25: struct literal field "amount" expects i64, got High
32:5-9: return type expects i64?, got High
34:5-10: return type expects i64, got Color&
37:5-11: cannot assign Color to i64
41:23-24: darray push expects i64, got Color
46:12-17: return type expects i64, got Color
48:5-10: return type expects u8, got Color
56:5-9: return type expects sview, got High
58:5-10: return type expects i64, got Shape
60:5-11: return type expects bool, got High
TEXT
cat >"$WORK/refused_forms.expected" <<'TEXT'
25:16-21: argument 1 to "listed" expects darray[sview], got i64
26:14-19: argument 1 to "lent" expects view[sview], got f64
27:15-20: argument 1 to "keyed" expects dict[i64, i64], got bool
28:16-21: argument 1 to "called" expects fn(i64) -> i64, got i64
31:16-20: argument 1 to "listed" expects darray[sview], got sview
32:16-20: argument 1 to "stored" expects darray[u8], got cstr
33:16-20: argument 1 to "paired" expects i64[2], got sview
34:15-19: argument 1 to "keyed" expects dict[i64, i64], got sview
37:21-22: argument 1 to "listed" expects darray[sview], got sview
38:18-19: argument 1 to "lent" expects view[sview], got darray[u8]
39:21-22: argument 1 to "stored" expects darray[u8], got i64[2]
40:21-22: argument 1 to "shown" expects sview, got dict[i64, i64]
43:17-20: argument 1 to "present" expects i64?, got Row
44:17-21: argument 1 to "present" expects i64?, got sview
45:17-22: argument 1 to "present" expects i64?, got Shade
46:17-22: argument 1 to "present" expects i64?, got bool
47:17-22: argument 1 to "present" expects i64?, got darray[sview]
48:20-21: argument 1 to "present" expects i64?, got darray[sview]
51:16-23: argument 1 to "listed" expects darray[sview], got fn(i64) -> i64
52:16-19: argument 1 to "called" expects fn(i64) -> i64, got Row
53:19-20: argument 1 to "called" expects fn(i64) -> i64, got i64
TEXT
cat >"$WORK/refused_items.expected" <<'TEXT'
15:33-38: argument 1 to "weight" expects Parcel&, got Order
18:32-37: list comprehension element expects Parcel, got Order
TEXT
REFUSED=(refused refused_addresses refused_enums refused_forms refused_items)
ACCEPTED=(accepted accepted_forms accepted_byte_addresses accepted_shared_fields accepted_broader_functions)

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
    for name in "${REFUSED[@]}"; do
        ! analyze "$name" "$compiler" || fail "$compiler accepted every value of $name.elisa"
        grep -v 'warning:' "$WORK/$name.$compiler.log" | sed -nE "s/.*$name\.elisa:([0-9]+:[0-9]+-[0-9]+: )/\1/p" | sed 's/got stack /got /' | LC_ALL=C sort -t: -k1,1n >"$WORK/$name.$compiler.errors" || true
        cmp -s "$WORK/$name.$compiler.errors" "$WORK/$name.expected" || {
            diff "$WORK/$name.expected" "$WORK/$name.$compiler.errors" >&2 || true
            fail "$compiler does not refuse each value of $name.elisa in the expected words"
        }
    done
    for name in "${ACCEPTED[@]}"; do
        analyze "$name" "$compiler" || {
            grep -v 'warning:' "$WORK/$name.$compiler.log" | head -n 20 >&2 || true
            fail "$compiler refused a value of $name.elisa"
        }
    done
done
for name in "${ACCEPTED[@]}"; do
    "$STAGE1" -O0 -emit exe -o "$WORK/$name" "$FIXTURES/$name.elisa" >"$WORK/$name.build.log" 2>&1 || {
        grep -v 'warning:' "$WORK/$name.build.log" | head -n 5 >&2 || true
        fail "stage1 did not build $name.elisa"
    }
    "$WORK/$name" || fail "a value of $name.elisa was used as another type than its own (exit $?)"
done

! "$STAGE1" -O0 -emit obj -o "$WORK/elements.o" "$FIXTURES/refused_elements.elisa" >"$WORK/elements.log" 2>&1 || fail "stage1 built refused_elements.elisa"
for function in of_dictionary of_generic; do
    grep -q "$function@[0-9]* (this value has another type than the place it is given for)" "$WORK/elements.log" || {
        grep -v 'warning:' "$WORK/elements.log" | head -n 5 >&2 || true
        fail "stage1 did not refuse the value in $function"
    }
done

echo "declared types smoke OK"
