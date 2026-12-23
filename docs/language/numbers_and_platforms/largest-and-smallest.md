# The larger and the smaller of two numbers

`std:collections.elisa` brings three functions that work on every integer and float type:

- `max(first, second)` gives the larger value;
- `min(first, second)` gives the smaller one;
- `clamp(value, low, high)` gives `low` for a value below it, `high` for a value above that,
  and otherwise the value itself. `low` must not be larger than `high`.

```elisa
include "std:collections.elisa"

def within(change: i64, limit: i64) -> i64:
    clamp(change, -limit, limit)

def main() -> i32:
    loss: f32 = 0.25
    return 1 if max(2, -1) != 2 or within(-40, 9) != -9
    return 2 if min(loss, 1) != 0.25        # the 1 becomes an f32
    0
```

They also work on any type of your own that joins the protocol `Ord`, and on `BigInt`.

## The type of the result

The result has the type of the arguments:

- Two arguments of one type give that type. A `u8` stays a `u8`.
- A literal takes the type of the other argument. Between literals only, the type is `i64`, or
  `f64` where one has a fraction.
- A whole-number argument beside a literal with a fraction gives an `f64`, so `max(count, 0.5)`
  loses nothing.
- Two number types give the one that holds the values of both, in either order: `i64` for a `u8`
  and an `i64`, and the float for an integer and a float. Where neither of them does, it is the
  next wider signed type: `i64` for a `u32` and an `i8`.
- No type holds the values of a `u64` or a `usize` and those of a signed type. The result then has
  the type of the first argument, and the other is converted to it. Convert one of them yourself
  to say which you mean.

This is not special to these functions. Any generic function whose parameters share one type
parameter, such as `def second[T](first: T, other: T) -> T`, takes its type in the same way.

With `usize` arguments the functions also tell the compiler what the result lies between, so an
index such as `values[min(position, last)]` can be proved to be inside the array.

## Values that are not a number

A comparison with a NaN is always false. `max` and `min` therefore give their *second* argument
when either of the two is NaN, and `clamp` gives a NaN value back unchanged. To skip missing
values, test for them first: `value != value` is true for a NaN only.

A constant may hold such a value, as `const MISSING: f64 = 0.0 / 0.0` and
`const LARGEST: f64 = 1.0 / 0.0` for the infinity above all numbers do.

## Your own functions of these names

A function of your own named `max`, `min` or `clamp` is used wherever its parameter types fit
the arguments, and the standard library's functions remain for all others. A second function
with the same parameters as one of the library's, `max(usize, usize)` or a generic
`max[T](T, T)`, is refused as a duplicate declaration. Put it in a module, where the calls of
that module find it first.
