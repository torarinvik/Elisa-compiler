#!/usr/bin/env bash
# A struct, a tuple, an array or an enum that holds a reference to an array of the caller: what grows
# through the reference is allocated where the array is, and stays when the function ends.
#
# Usage: test/parity/regions_and_memory/owned_regions/held_reference_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/held-reference.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "held reference smoke FAIL: $1" >&2; exit 1; }

cat > "$work/program.elisa" <<'PROGRAM'
struct Holder:
    items: mutable darray[usize]&

struct Mixed:
    own: mutable darray[usize]
    items: mutable darray[usize]&

struct Counted:
    items: mutable darray[usize]&
    count: usize

struct Outer:
    holder: Holder

struct Box[T]:
    value: T

def same(values: mutable darray[usize]&) -> mutable darray[usize]&:
    values

def grow(values: mutable darray[usize]&) -> void can[Memory.Allocate]:
    for turn in 0..<20 |values|:
        values.push(turn)

def grow_held(holder: mutable Holder&) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def noise(count: usize) -> usize can[Memory.Allocate]:
    kept: mutable darray[usize] = []
    for index in 0..<count |kept|:
        kept.push(index + 1000)
    kept.count

def held(values: mutable darray[usize]&) -> Holder:
    Holder{items: values}

def each(count: usize, action: fn(usize) -> void can[Memory.Allocate]) -> void can[Memory.Allocate]:
    for turn in 0..<count:
        action(turn)

def struct_field(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def field_out(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    own: darray[usize] = [500 for _ in 0..<30]
    return if own.count != 30
    holder: Holder = Holder{items: edges}
    other: mutable darray[usize]& = holder.items
    for turn in 0..<20 |other|:
        other.push(turn)

def field_out_untyped(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    own: darray[usize] = [500 for _ in 0..<30]
    return if own.count != 30
    holder: Holder = Holder{items: edges}
    other = holder.items
    for turn in 0..<20 |other|:
        other.push(turn)

def tuple_part(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    own: darray[usize] = [500 for _ in 0..<30]
    return if own.count != 30
    pair: (items: mutable darray[usize]&, count: usize) = (edges, 3)
    other: mutable darray[usize]& = pair.items
    for turn in 0..<20 |other|:
        other.push(turn)

def tuple_field(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    pair: (items: mutable darray[usize]&, count: usize) = (edges, 3)
    for turn in 0..<20 |pair|:
        pair.items.push(turn)

def taken_apart(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    other, count = (edges, 3)
    return if count != 3
    for turn in 0..<20 |other|:
        other.push(turn)

def taken_apart_tuple(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    pair: (items: mutable darray[usize]&, count: usize) = (edges, 3)
    other, count = pair
    return if count != 3
    for turn in 0..<20 |other|:
        other.push(turn)

def struct_in_struct(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    outer: Outer = Outer{holder: Holder{items: edges}}
    for turn in 0..<20 |outer|:
        outer.holder.items.push(turn)

def struct_copied(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    first: Holder = Holder{items: edges}
    second: Holder = first
    for turn in 0..<20 |second|:
        second.items.push(turn)

def struct_inside(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    first: Holder = Holder{items: edges}
    outer: Outer = Outer{holder: first}
    for turn in 0..<20 |outer|:
        outer.holder.items.push(turn)

def holder_untyped(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder = Holder{items: edges}
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def through_same(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: same(edges)}
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def through_function(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = held(edges)
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def passed_on(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    grow(holder.items)

def generic_box(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    box: Box[mutable darray[usize]&] = Box[mutable darray[usize]&]{value: edges}
    for turn in 0..<20 |box|:
        box.value.push(turn)

def chosen(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges} if edges.count == 0 else Holder{items: edges}
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def mixed_own(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    mixed: mutable Mixed = Mixed{own: [], items: edges}
    for turn in 0..<20 |mixed|:
        mixed.own.push(turn)
        mixed.items.push(turn)
    return if mixed.own.count != 20

def own_array(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    holder: Holder = Holder{items: &local}
    for turn in 0..<20 |holder|:
        holder.items.push(turn)
    grow(edges) if local.count == 20

def array_of_holders(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] = [Holder{items: edges}]
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def loop_variable(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] = [Holder{items: edges}]
    for holder in holders:
        for turn in 0..<20 |holder|:
            holder.items.push(turn)

def two_callers_one_struct(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    first: Holder = Holder{items: edges}
    second: Holder = Holder{items: &local}
    for turn in 0..<20 |first, second|:
        first.items.push(turn)
        second.items.push(turn)

def reassigned(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    holder: mutable Holder = Holder{items: &local}
    holder <- Holder{items: edges}
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def field_assigned(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    holder: mutable Holder = Holder{items: &local}
    holder.items <- edges
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def loop_value(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder =
        inner: Holder = Holder{items: edges}
        inner
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def extended(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    holder.items.extend([turn for turn in 0..<20])

def appended(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    for turn in 0..<20 |holder|:
        holder.items += turn

def inner_region(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    region scratch(4096):
        holder: Holder = Holder{items: &local}
        for turn in 0..<20 |holder|:
            holder.items.push(turn)
    _ = noise(100)
    for place, value in local.enumerate():
        return if value != place
    grow(edges) if local.count == 20

def in_a_region(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    region scratch(4096):
        holder: Holder = Holder{items: edges}
        for turn in 0..<20 |holder|:
            holder.items.push(turn)

def nested_array(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[darray[Holder]] = [[Holder{items: edges}]]
    for turn in 0..<20 |holders|:
        holders[0][0].items.push(turn)

def block_value_array(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] =
        inner: Holder = Holder{items: edges}
        [inner, inner]
    for turn in 0..<20 |holders|:
        holders[1].items.push(turn)

def counted_field(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    counted: Counted = Counted{items: edges, count: edges.count + 1}
    for turn in 0..<20 |counted|:
        counted.items.push(turn)
    return if counted.count != 1

def pushed_holder(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: mutable darray[Holder] = []
    holders.push(Holder{items: edges})
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def threaded_push(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: mutable darray[Holder] = []
    holders <- holders.push(Holder{items: edges})
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def keep_in(holders: mutable darray[Holder]&, items: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders.push(Holder{items: items})

def stored_by_call(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: mutable darray[Holder] = []
    keep_in(&holders, edges)
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def element_set(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    holders: mutable darray[Holder] = [Holder{items: &local}]
    holders[0] <- Holder{items: edges}
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def local_view(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] = [Holder{items: edges}]
    shown: view[Holder] = holders[:]
    for turn in 0..<20 |shown|:
        shown[0].items.push(turn)

struct Maybe:
    items: mutable darray[usize]&?

def optional_field(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    maybe: Maybe = Maybe{items: edges}
    if maybe.items is found:
        for turn in 0..<20 |found|:
            found.push(turn)

def pushed_in_a_loop(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: mutable darray[Holder] = []
    while holders.count < 1 |holders|:
        holders.push(Holder{items: edges})
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def loop_over_refs(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    parts: darray[mutable darray[usize]&] = [edges]
    for part in parts:
        for turn in 0..<20 |part|:
            part.push(turn)

def assigned_field_through_reference(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    local: mutable darray[usize] = []
    holder: mutable Holder = Holder{items: &local}
    named: mutable Holder& = &holder
    named.items <- edges
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def through_named(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    own: darray[usize] = [500 for _ in 0..<30]
    return if own.count != 30
    holder: mutable Holder = Holder{items: edges}
    named: mutable Holder& = &holder
    for turn in 0..<20 |named|:
        named.items.push(turn)

effect CapturedReference:
    def keep(number: usize) -> usize

handler static CapturedReferenceKept(items: mutable darray[usize]&) for CapturedReference:
    def keep(number: usize) -> usize:
        items.push(number)
        number

def asked_captured_reference(number: usize) -> usize can[CapturedReference]:
    CapturedReference.keep(number)

def captured_reference(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    can CapturedReference with CapturedReferenceKept(edges):
        for turn in 0..<20:
            _ = asked_captured_reference(turn)

effect CapturedThreaded:
    def keep(number: usize) -> usize

handler static CapturedThreadedKept(items: mutable darray[usize]&) for CapturedThreaded:
    def keep(number: usize) -> usize:
        items <- items.push(number)
        number

def asked_captured_threaded(number: usize) -> usize can[CapturedThreaded]:
    CapturedThreaded.keep(number)

def captured_threaded(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    can CapturedThreaded with CapturedThreadedKept(edges):
        for turn in 0..<20:
            _ = asked_captured_threaded(turn)

effect CapturedByAFunction:
    def keep(number: usize) -> usize

def grow_one(items: mutable darray[usize]&, number: usize) -> void can[Memory.Allocate]:
    items.push(number)

handler static CapturedByAFunctionKept(items: mutable darray[usize]&) for CapturedByAFunction:
    def keep(number: usize) -> usize:
        grow_one(items, number)
        number

def asked_captured_by_a_function(number: usize) -> usize can[CapturedByAFunction]:
    CapturedByAFunction.keep(number)

def captured_by_a_function(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    can CapturedByAFunction with CapturedByAFunctionKept(edges):
        for turn in 0..<20:
            _ = asked_captured_by_a_function(turn)

struct Rows:
    values: mutable darray[i64]
    ends: mutable darray[i64]

struct RowPair:
    first: mutable Rows
    second: mutable Rows

def widen(rows: mutable Rows&, count: usize) -> void can[Memory.Allocate, Abort.Panic]:
    rows.values.resize(count)
    rows.ends.resize(count)

def all_widened(pair: mutable RowPair&, count: usize) -> void can[Memory.Allocate, Abort.Panic]:
    for rows in [&pair.first, &pair.second]:
        widen(rows, count)

# The variable of the loop is another name for each row.
def each_row_grown(rows: mutable darray[darray[usize]]&) -> void can[Memory.Allocate]:
    for mutable row in rows:
        for turn in 0..<20 |row|:
            row.push(turn)

def rows_are_grown() -> bool can[Memory.Allocate, Abort.Panic]:
    rows: mutable darray[darray[usize]] = [[], []]
    each_row_grown(&rows)
    is_grown(&rows[0]) and is_grown(&rows[1])

def is_grown(values: darray[usize]&) -> bool can[Memory.Allocate]:
    noise(100) == 100 and values.count == 20 and not (any place, value in values.enumerate() where value != place)

def pair_is_grown() -> bool can[Memory.Allocate, Abort.Panic]:
    pair: mutable RowPair = RowPair{first: Rows{values: [], ends: []}, second: Rows{values: [], ends: []}}
    all_widened(&pair, 300)
    return false if noise(5000) != 5000 or pair.first.values.count != 300 or pair.second.ends.count != 300
    not (any value in pair.first.values where value != 0) and not (any value in pair.second.ends where value != 0)

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        return 200 if not pair_is_grown()
        return 201 if not rows_are_grown()
        values_1: mutable darray[usize] = []
        struct_field(&values_1)
        return 1 if not is_grown(&values_1)
        values_2: mutable darray[usize] = []
        field_out(&values_2)
        return 2 if not is_grown(&values_2)
        values_3: mutable darray[usize] = []
        field_out_untyped(&values_3)
        return 3 if not is_grown(&values_3)
        values_4: mutable darray[usize] = []
        tuple_part(&values_4)
        return 4 if not is_grown(&values_4)
        values_5: mutable darray[usize] = []
        tuple_field(&values_5)
        return 5 if not is_grown(&values_5)
        values_6: mutable darray[usize] = []
        taken_apart(&values_6)
        return 6 if not is_grown(&values_6)
        values_7: mutable darray[usize] = []
        taken_apart_tuple(&values_7)
        return 7 if not is_grown(&values_7)
        values_8: mutable darray[usize] = []
        struct_in_struct(&values_8)
        return 8 if not is_grown(&values_8)
        values_9: mutable darray[usize] = []
        struct_copied(&values_9)
        return 9 if not is_grown(&values_9)
        values_10: mutable darray[usize] = []
        struct_inside(&values_10)
        return 10 if not is_grown(&values_10)
        values_11: mutable darray[usize] = []
        holder_untyped(&values_11)
        return 11 if not is_grown(&values_11)
        values_12: mutable darray[usize] = []
        through_same(&values_12)
        return 12 if not is_grown(&values_12)
        values_13: mutable darray[usize] = []
        through_function(&values_13)
        return 13 if not is_grown(&values_13)
        values_14: mutable darray[usize] = []
        passed_on(&values_14)
        return 14 if not is_grown(&values_14)
        values_15: mutable darray[usize] = []
        generic_box(&values_15)
        return 15 if not is_grown(&values_15)
        values_16: mutable darray[usize] = []
        chosen(&values_16)
        return 16 if not is_grown(&values_16)
        values_17: mutable darray[usize] = []
        mixed_own(&values_17)
        return 17 if not is_grown(&values_17)
        values_18: mutable darray[usize] = []
        own_array(&values_18)
        return 18 if not is_grown(&values_18)
        values_19: mutable darray[usize] = []
        array_of_holders(&values_19)
        return 19 if not is_grown(&values_19)
        values_20: mutable darray[usize] = []
        loop_variable(&values_20)
        return 20 if not is_grown(&values_20)
        values_21: mutable darray[usize] = []
        two_callers_one_struct(&values_21)
        return 21 if not is_grown(&values_21)
        values_22: mutable darray[usize] = []
        reassigned(&values_22)
        return 22 if not is_grown(&values_22)
        values_23: mutable darray[usize] = []
        field_assigned(&values_23)
        return 23 if not is_grown(&values_23)
        values_24: mutable darray[usize] = []
        loop_value(&values_24)
        return 24 if not is_grown(&values_24)
        values_25: mutable darray[usize] = []
        extended(&values_25)
        return 25 if not is_grown(&values_25)
        values_26: mutable darray[usize] = []
        appended(&values_26)
        return 26 if not is_grown(&values_26)
        values_27: mutable darray[usize] = []
        inner_region(&values_27)
        return 27 if not is_grown(&values_27)
        values_28: mutable darray[usize] = []
        in_a_region(&values_28)
        return 28 if not is_grown(&values_28)
        values_29: mutable darray[usize] = []
        nested_array(&values_29)
        return 29 if not is_grown(&values_29)
        values_30: mutable darray[usize] = []
        block_value_array(&values_30)
        return 30 if not is_grown(&values_30)
        values_31: mutable darray[usize] = []
        counted_field(&values_31)
        return 31 if not is_grown(&values_31)
        values_32: mutable darray[usize] = []
        pushed_holder(&values_32)
        return 32 if not is_grown(&values_32)
        values_33: mutable darray[usize] = []
        threaded_push(&values_33)
        return 33 if not is_grown(&values_33)
        values_34: mutable darray[usize] = []
        stored_by_call(&values_34)
        return 34 if not is_grown(&values_34)
        values_35: mutable darray[usize] = []
        element_set(&values_35)
        return 35 if not is_grown(&values_35)
        values_36: mutable darray[usize] = []
        local_view(&values_36)
        return 36 if not is_grown(&values_36)
        values_37: mutable darray[usize] = []
        optional_field(&values_37)
        return 37 if not is_grown(&values_37)
        values_38: mutable darray[usize] = []
        pushed_in_a_loop(&values_38)
        return 38 if not is_grown(&values_38)
        values_39: mutable darray[usize] = []
        loop_over_refs(&values_39)
        return 39 if not is_grown(&values_39)
        values_40: mutable darray[usize] = []
        assigned_field_through_reference(&values_40)
        return 40 if not is_grown(&values_40)
        values_41: mutable darray[usize] = []
        through_named(&values_41)
        return 41 if not is_grown(&values_41)
        values_42: mutable darray[usize] = []
        captured_reference(&values_42)
        return 42 if not is_grown(&values_42)
        values_43: mutable darray[usize] = []
        captured_threaded(&values_43)
        return 43 if not is_grown(&values_43)
        values_44: mutable darray[usize] = []
        captured_by_a_function(&values_44)
        return 44 if not is_grown(&values_44)
        0
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$work/program.elisa" > "$work/log" 2>&1 ||
    { grep -v warning: "$work/log" >&2; fail "does not build at $level"; }
  status=0; "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "form $status loses what grew at $level"
done
echo "held reference smoke PASS"
