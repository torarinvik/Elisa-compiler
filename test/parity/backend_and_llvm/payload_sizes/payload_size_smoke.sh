#!/usr/bin/env bash
# An enum is as large as its largest payload, wherever it is stored. A payload that is a struct, a
# table or another enum has its size only once all types are registered, and what holds the enum
# has to wait for it: laid out too early, building it writes past its end.
#
# Usage: test/parity/backend_and_llvm/payload_sizes/payload_size_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/payload-size.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "payload size smoke FAIL: $1" >&2; exit 1; }
# The programs with a packed enum name its store's arena.
export ELISACORE_STD_INTERNALS=1

cat > "$work/quad" <<'PROGRAM'
struct Quad:
    a: i64
    b: i64
    c: i64
    d: i64

def quad(first: i64) -> Quad:
    Quad{a: first, b: first + 1, c: first + 2, d: first + 3}

def total(value: Quad) -> i64:
    value.a + value.b + value.c + value.d

PROGRAM
cat > "$work/part" <<'PROGRAM'
enum Part:
    None
    Some(one: Quad)

def read(part: Part) -> i64:
    match part:
        Part.Some(one): total(one)
        Part.None: 0

PROGRAM

# Builds standard input at -O0 and -O2 and expects exit status 0.
runs() {
  local name="$1" level status
  cat > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/$name.log" 2>&1 ||
      { cat "$work/$name.log" >&2; fail "$name does not build at $level"; }
    status=0; "$work/$name" || status=$?
    [ "$status" -eq 0 ] || fail "$name exits with $status at $level"
  done
}

# checks TYPE VALUE TOTAL: a program's end. Model.part has this type and value, and TOTAL reads it
# from `built`. The value stands between fields, between locals, between the fields of another
# struct and between array elements, and what is around it has to keep its content.
checks() {
  cat <<PROGRAM
struct Around:
    left: i64[4]
    model: Model
    right: i64[4]

def model() -> Model:
    Model{before: 7, part: $2, after: 9}

def right(built: Model) -> bool:
    built.before == 7 and built.after == 9 and $3 == 46

def untouched(numbers: i64[4]) -> bool:
    numbers[0] == 5 and numbers[1] == 6 and numbers[2] == 7 and numbers[3] == 8

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    left: i64[4] = [5, 6, 7, 8]
    built: Model = Model{before: 7, part: $2, after: 9}
    right_side: i64[4] = [5, 6, 7, 8]
    return 1 if not right(built) or not untouched(left) or not untouched(right_side)
    return 2 if not right(model())
    around: Around = Around{left: [5, 6, 7, 8], model: model(), right: [5, 6, 7, 8]}
    return 3 if not right(around.model) or not untouched(around.left) or not untouched(around.right)
    first: darray[i64] = [index for index in 0..<4]
    rows: darray[Model] = [model() for _ in 0..<5]
    last: darray[i64] = [index for index in 0..<4]
    for row in rows:
        return 4 if not right(row)
    for index in 0..<4:
        return 5 if first[index] != index.i64() or last[index] != index.i64()
    0
PROGRAM
}

model_of() { printf 'struct Model:\n    before: i64\n    part: %s\n    after: i64\n\n' "$1"; }

# holds NAME TYPE VALUE TOTAL: a struct with this field, declared before the types that it needs.
# Standard input declares further types.
holds() {
  { echo 'include "std:collections.elisa"'; echo; model_of "$2"; cat - "$work/part" "$work/quad"; checks "$2" "$3" "$4"; } | runs "$1"
}

SOME='Part.Some(one: quad(10))'
holds field 'Part' "$SOME" 'read(built.part)' < /dev/null
holds optional_field 'Part?' "$SOME" '(read(built.part) if built.part != null else 0)' < /dev/null
holds array_field 'Part[2]' "[$SOME, Part.Some(one: quad(20))]" 'read(built.part[0]) + read(built.part[1]) - 86' < /dev/null
holds tuple_field '(part: Part, number: i64)' "(part: $SOME, number: 4)" 'read(built.part.part) + built.part.number - 4' < /dev/null
holds generic_field 'Box[Part]' "Box[Part]{before: 1, value: $SOME, after: 2}" \
  'read(built.part.value) + built.part.before + built.part.after - 3' <<'PROGRAM'
struct Box[T]:
    before: i64
    value: T
    after: i64

PROGRAM

# outer NAME PAYLOAD VALUE READ TOTAL: an enum declared before what its payload is made of.
outer() {
  { cat; cat <<PROGRAM
enum Outer:
    None
    Some($2)

def read_outer(outer: Outer) -> i64:
    match outer:
        Outer.Some($4
        Outer.None: 0

PROGRAM
  } > "$work/$1.outer"
  holds "$1" 'Outer' "Outer.Some($3)" "read_outer(built.part) - $5" < "$work/$1.outer"
}
outer enum_in_enum 'inner: Part' "inner: $SOME" 'inner): read(inner)' 0 < /dev/null
outer two_structs 'one: Quad, two: Quad' 'one: quad(10), two: quad(20)' 'one, two): total(one) + total(two)' 86 < /dev/null
outer array_payload 'pair: Quad[2]' 'pair: [quad(10), quad(20)]' 'pair): total(pair[0]) + total(pair[1])' 86 < /dev/null
outer enum_in_struct_in_enum 'middle: Middle' "middle: Middle{left: 1, part: $SOME, right: 2}" \
  'middle): read(middle.part) + middle.left + middle.right' 3 <<'PROGRAM'
struct Middle:
    left: i64
    part: Part
    right: i64

PROGRAM
outer generic_payload 'box: Box[Quad]' 'box: Box[Quad]{value: quad(10), extra: 5}' \
  'box): total(box.value) + box.extra' 5 <<'PROGRAM'
struct Box[T]:
    value: T
    extra: i64

PROGRAM

# A payload that may be absent, alone and beside another field.
outer optional_number 'value: i64?' 'value: 77' 'value): get value else -1' 31 < /dev/null
outer optional_text 'text: sview?' 'text: "present"' 'text): (get text else "").len.i64() * 10' 24 < /dev/null
outer optional_struct 'one: Quad?' 'one: quad(10)' 'one): total(get one else quad(0))' 0 < /dev/null
outer optional_enum 'inner: Part?' "inner: $SOME" 'inner): read(get inner else Part.None)' 0 < /dev/null
outer number_and_optional 'number: i64, one: Quad?' 'number: 4, one: quad(10)' \
  'number, one): number + total(get one else quad(0))' 4 < /dev/null
outer optional_and_number 'text: sview?, number: i64' 'text: "present", number: 39' \
  'text, number): (get text else "").len.i64() + number' 0 < /dev/null
runs optional_payloads <<'PROGRAM'
include "std:collections.elisa"

struct Place:
    line: i64
    name: sview

enum Part:
    None
    Number(value: i64?)
    Flag(value: bool?)
    Text(value: sview?)
    At(place: Place?)
    Rows(rows: darray[i64]?)
    Named(name: sview, value: i64?)

def read(part: Part) -> i64:
    match part:
        Part.Number(value): get value else -1
        Part.Flag(value): (1 if value else 0) if value != null else -2
        Part.Text(value): value.len.i64() if value != null else -3
        Part.At(place): place.line + place.name.len.i64() if place != null else -4
        Part.Rows(rows): rows.count.i64() if rows != null else -5
        Part.Named(name, value): name.len.i64() * 100 + (get value else -6)
        Part.None: -7

def number_of(part: Part) -> i64:
    if part is Part.Number(value):
        return get value else -1
    -8

def print_number(part: Part) -> i64:
    match part:
        Part.Number(value):
            return -1 if value == null
            return value
        Part.Named(_, value):
            return get value else -6
        _:
            return -9

def number(present: bool) -> i64?:
    12 if present else null

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    parts: Part[7] = [Part.None, Part.Number(number(true)), Part.Flag(false), Part.Text("four"), Part.At(Place{line: 20, name: "abc"}), Part.Rows([1, 2, 3]), Part.Named("ab", 5)]
    expected: i64[7] = [-7, 12, 0, 4, 23, 3, 205]
    for index in 0..<7:
        return index.i32() + 1 if read(parts[index]) != expected[index]
    absent: darray[Part] = [Part.Number(number(false)), Part.Flag(null), Part.Text(null), Part.At(null), Part.Rows(null), Part.Named("ab", null)]
    missing: i64[6] = [-1, -2, -3, -4, -5, 194]
    for index in 0..<6:
        return index.i32() + 11 if read(absent[index]) != missing[index]
    return 21 if number_of(parts[1]) != 12 or number_of(absent[0]) != -1 or number_of(parts[2]) != -8
    return 22 if print_number(parts[1]) != 12 or print_number(absent[0]) != -1
    return 23 if print_number(parts[6]) != 5 or print_number(absent[5]) != -6 or print_number(parts[0]) != -9
    0
PROGRAM

# The same with the types declared first, in a module, and in another file.
READ='read(built.part)'
{ echo 'include "std:collections.elisa"'; echo; cat "$work/quad" "$work/part"; model_of Part; checks Part "$SOME" "$READ"; } | runs types_first
{ echo 'include "std:collections.elisa"'; echo; model_of Part; echo 'include "./parts.elisa"'; echo; checks Part "$SOME" "$READ"; } > "$work/in_a_file"
cat "$work/part" "$work/quad" > "$work/parts.elisa"
runs in_another_file < "$work/in_a_file"
{ echo 'include "std:collections.elisa"'; echo; model_of Shapes::Part
  cat "$work/quad"
  cat <<'PROGRAM'
module Shapes:
    public:
        enum Part:
            None
            Some(one: Corners)

        struct Corners:
            a: i64
            b: i64
            c: i64
            d: i64

def read(part: Shapes::Part) -> i64:
    match part:
        Shapes::Part.Some(one): one.a + one.b + one.c + one.d
        Shapes::Part.None: 0

PROGRAM
  checks Shapes::Part 'Shapes::Part.Some(one: Shapes::Corners{a: 10, b: 11, c: 12, d: 13})' "$READ"
} | runs in_a_module

# Two learners whose parameters are in arrays: the second one's length was written over.
runs arrays_in_payloads <<'PROGRAM'
include "std:collections.elisa"

error Bad:
    Empty

struct Network:
    parameters: mutable darray[f64]
    width: i64

enum Head:
    Absent
    Present(network: Network)

struct Model:
    first: Head
    second: Head

def learner(count: usize) -> Network error[Bad] can[Memory.Allocate, Abort.Panic]:
    raise Bad.Empty if count == 0
    Network{parameters: [1.5 for _ in 0..<count], width: count.i64()}

def head(count: usize) -> Head error[Bad] can[Memory.Allocate, Abort.Panic]:
    Head.Present(network: try learner(count))

def model(first: usize, second: usize) -> Model error[Bad] can[Memory.Allocate, Abort.Panic]:
    Model{first: try head(first), second: try head(second)}

def width(head: Head) -> i64:
    match head:
        Head.Present(network): network.width + network.parameters.count.i64()
        Head.Absent: 0

def checked() -> i32 error[Bad] can[Memory.Allocate, Abort.Panic]:
    built: Model = try model(600, 40)
    0 if width(built.first) == 1200 and width(built.second) == 80 else 1

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    catch checked():
        code: code
        error _: 2
PROGRAM

# rows NAME VARIANTS ARMS FIRST SECOND THIRD TOTAL: the rows of a packed enum are as wide as its
# widest payload. Three rows stand side by side in the store, and none may reach into the next.
rows() {
  { cat "$work/quad"; cat <<PROGRAM
packed enum Tree:
    Leaf
$2

def read_trees(owner: Arena) -> i64:
    store: Tree.Store[Local] = Tree.Store(owner)
    result: mutable i64 = 0
    in store:
        first: Tree = new Tree.$4
        second: Tree = new Tree.$5
        third: Tree = new Tree.$6
        for tree in [first, second, third] |result|:
            result <- result * 1000 + match tree:
$3
                Tree.Leaf: 1
    return result

def main() -> i32:
    region memory(4096):
        return 0 if read_trees(memory) == $7 else 1
PROGRAM
  } | runs "$1"
}
ONE='                Tree.One(one): total(one)'
TWO='                Tree.Two(one, two): total(one) + total(two)'
rows packed_struct '    One(one: Quad)' "$ONE" 'One(one: quad(10))' 'One(one: quad(20))' 'One(one: quad(30))' 46086126
rows packed_two_structs '    Two(one: Quad, two: Quad)' "$TWO" 'Two(one: quad(10), two: quad(1))' \
  'Two(one: quad(20), two: quad(1))' 'Two(one: quad(30), two: quad(1))' 56096136
rows packed_narrow_and_wide $'    One(one: Quad)\n    Two(one: Quad, two: Quad)' "$ONE"$'\n'"$TWO" \
  'Two(one: quad(10), two: quad(1))' 'One(one: quad(20))' 'Two(one: quad(30), two: quad(1))' 56086136

# An error whose only content may be absent.
runs error_with_optional <<'PROGRAM'
error Missing:
    Number(value: i64?)
    Text(value: sview?)
    Place(line: i64, name: Name?)

struct Name:
    text: sview
    length: i64

def fail(value: i64?) -> i64 error[Missing]:
    raise Missing.Number(value)

def fail_text(value: sview?) -> i64 error[Missing]:
    raise Missing.Text(value)

def fail_place(name: Name?) -> i64 error[Missing]:
    raise Missing.Place(8, name)

def main() -> i32:
    number: i64 = catch fail(77):
        result: result
        Missing.Number(value): get value else 1
        Missing.Text(_): 2
        Missing.Place(_, _): 4
    length: i64 = catch fail_text("absent"):
        result: result
        Missing.Number(_): 3
        Missing.Text(value): (get value else "").len.i64()
        Missing.Place(_, _): 4
    place: i64 = catch fail_place(Name{text: "abc", length: 30}):
        result: result
        Missing.Place(line, name): line + (name.length + name.text.len.i64() if name != null else 0)
        error _: 5
    0 if number == 77 and length == 6 and place == 41 else 1
PROGRAM

# What is compared with C has the size that the code uses.
cat > "$work/model.h" <<'HEADER'
#include <stdint.h>
typedef struct { int32_t variant; int64_t payload[4]; } Part;
typedef struct { int64_t before; Part part; int64_t after; } Model;
HEADER
{ cat <<'PROGRAM'
@c_bind("model.h", "Model")
struct Model layout(c):
    before: i64
    part: Part
    after: i64

PROGRAM
  cat "$work/part" "$work/quad"; echo 'def main() -> i32:'; echo '    0'
} > "$work/bound.elisa"
CPATH="$work" "$ELISAC" -emit c-bind-check "$work/bound.elisa" > "$work/bound.log" 2>&1 ||
  { cat "$work/bound.log" >&2; fail "the layout compared with C differs"; }

echo "payload size smoke PASS"
