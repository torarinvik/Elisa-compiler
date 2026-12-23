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

`_` as the last field of a struct pattern stands for the fields that it does not name. A field can
hold another pattern: a struct, a variant of an enum, a literal or `A or B`.

A `match` over a bool has the arms `true:` and `false:`, and is complete with both. A `match` that
gives a value and may leave one out is refused; a last arm `_:` completes it.

A function that may raise is matched with `match try f(x):`, where an error leaves the function, or
with `catch f(x):`, which has arms for the errors. `match f(x):` alone is refused.

`test/parity/control_flow_and_patterns/pattern_matching/match_by_parts_smoke.sh` runs such matches and
checks what is refused.
