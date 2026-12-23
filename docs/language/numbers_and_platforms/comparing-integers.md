# Comparing integers of different types

`<`, `<=`, `>`, `>=`, `==` and `!=` say what is true of the two values, whatever their types
and whichever is written first:

```elisa
def is_before(place: i64, values: view[f32]) -> bool:
    place < values.len          # true for every negative place
```

`place < values.len` and `values.len > place` always agree. An `i32` compared with an `i64`
keeps all of the `i64`, and -1 is never equal to the largest `u64`. Nothing has to be converted
first, and a conversion can only spoil the answer: `place.usize() < values.len` is false for -1.

The same holds where a comparison is not written with an operator: for `in` with a range or a
list, and for a pinned pattern such as `^wanted` in a `match`.

A literal takes the type of the other operand. One that does not fit there is an error for the
types below 64 bits ([integer widths](integer-types-and-c-abi.md)); beside a 64-bit number it is
compared as the number it is, so `values.len > -1` is always true.

## What it costs

Nothing where one type holds the values of both, as `i64` does for an `i64` and a `u32`. Beside an
unsigned type of the same or a greater width, a signed number has its sign tested as well. That
test is left out where the sign is known, or where the unsigned number fits the signed type:

- a constant;
- a number converted from a narrower unsigned type;
- a loop variable of a range that starts at zero or above, and the position that `enumerate` gives;
- the length of an array, a view or a string, which is at most the largest `isize`. So that this
  is true of every view, `view_from_parts` requires it, and an exported function that takes a
  view stops the program for a longer one.

On the GPU, Metal compares as C++ does, so `-emit msl` writes such a comparison in `long`, or with
a test of the sign beside a 64-bit unsigned number.

## Difference from stage0

stage0 converts the right operand to the type of the left one and compares there. It says that
`-1 < 7` is true for an `i64` and a `u64`, but that `7 > -1` is false for the same two numbers,
and that an `i32` of -5 equals an `i64` of 4294967291.

`test/parity/backend_and_llvm/arithmetic/integer_comparison_smoke.sh` checks every rule on this
page, and `test/parity/webassembly_and_gpu/gpu_kernels/msl_comparison_smoke.sh` what Metal gets.
