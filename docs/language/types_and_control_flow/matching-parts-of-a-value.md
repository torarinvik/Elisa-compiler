# Matching parts of a value

An arm of a `match` can take a struct or a tuple apart, test some of its parts and name others. The
arms are tried in order, and what is matched is computed once, before the first of them:

```elisa
struct Pair:
    left: i64
    right: i64

def described(pair: Pair) -> i64:
    match pair:
        Pair{left: 1, _}: 10
        Pair{left, right} if left > right: left
        Pair{right, _}: right

def two(number: i64) -> (first: i64, second: i64):
    (number, number * 2)

def summed(number: i64) -> i64:
    match two(number):
        1, second: second
        first, 4: first + 100
        first, second: first + second
```

The type of a tuple names its parts, as `(first: i64, second: i64)`; `(i64, i64)` is refused. A tuple
that is written out may leave the names away.

`_` as the last field of a struct pattern stands for the fields that it does not name. A field can
hold another pattern: a struct, a variant of an enum, a literal or `A or B`. The variant has to be of the
enum that the field has: a variant of another enum is refused, even where both share their names.

## Names in a pattern

A new name in a pattern names the part that stands there. The name of a constant is no new name: it
compares with the constant, in every part of a pattern and in the arms of a `when`:

```elisa
const LOW: i64 = 3
const HIGH: i64 = 7

def place(first: i64, second: i64) -> i64:
    match first, second:
        LOW, HIGH: 1
        LOW, other: other
        _, _: 0
```

The nearest declaration of the name counts, then a selective `using`, then one of a whole module. A
name that a pattern cannot compare with is refused, so that no arm takes every value by mistake:

- the name of a type. A whole family of variants is written with a name or `_`: `Round shape:` or
  `Round _:`, not `Round:`. The names of the language's own collections, `set`, `dict`, `view`,
  `array` and `darray`, are free;
- a constant where the pattern only names parts, as in `let Point{across: LIMIT} = point` and after
  `is`;
- a constant that is no number, text, character, truth value or variant of an enum;
- a constant that a local or a parameter of the same name hides.

The first arm of a `catch` names the result, and may use the name of any type for it. The other arms
may name an error by its bare variant, also where a constant has that name.

## Enums that extend another one

Every value of `enum Child is Base` is a `Base`. The other way needs a test, for a `Base` may be a case
that `Child` does not have:

```elisa
def rank(value: Child) -> i64: ...

def ranked(value: Base) -> i64:
    return rank(value) if value is Child
    0

def matched(value: Base) -> i64:
    match value:
        Child other: rank(other)
        _: 0
```

`value is Child.Green`, `value == Child.Green` and the arm `Child.Green:` show as much. The test counts
for a local or a field until that is given another value, and after an `if` only where both ways have
it. Without a test the value is refused, and the refusal names the cases that do not fit.

What holds such an enum can be read as one that holds the parent, but not changed as one:

```elisa
def total(rows: darray[Base]&) -> i64: ...
def paint(rows: mutable darray[Base]&) -> void: ...

total(&children)                        # a darray[Child] is read as a darray[Base]
paint(&children)                        # refused: `children` could be left with a Base.Red
shelf = Shelf{rows: children}           # refused: both would hold the same elements
shelf = Shelf{rows: children.clone()}   # a copy, or `move children`, belongs to the shelf alone
```

The same is true of a dict, a set, a fixed array, an optional, a tuple, a struct with a type parameter
and the enum itself: what is lent as `mutable T&` has exactly the type `T`.

## Complete matches

A `match` over an enum names every case or ends with `_:`. That holds for any value of the enum: a
name, an element, a field, what a call gives, the element of a loop or a reference. The refusal lists
the cases that are missing. An arm with a condition, `Kind.View(size) if size > 3:`, does not count for
its case.

A `match` over a bool has the arms `true:` and `false:`, and is complete with both. A `match` that
gives a value and may leave one out is refused; a last arm `_:` completes it. This holds wherever the `match` stands,
also as an argument, an operand or the value of another arm.

`_ if CONDITION:` leaves what its condition refuses to the arms after it. Without a condition `_` takes
everything, so it must be the last arm.

`match first, second:` and `match node in store:`, for a node of a packed enum, give a value like any
other `match`: `result: i64 = match first, second:`.

A function that may raise is matched with `match try f(x):`, where an error leaves the function, or
with `catch f(x):`, which has arms for the errors. `match f(x):` alone is refused.

`test/parity/control_flow_and_patterns/pattern_matching/match_by_parts_smoke.sh` runs such matches and
checks what is refused. The names are checked by the two smokes in
`test/parity/control_flow_and_patterns/known_names`, and the values and conditions by those in
`test/parity/control_flow_and_patterns/match_forms`.
