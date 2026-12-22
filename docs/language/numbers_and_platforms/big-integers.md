# Integers of any size

`include "std:elisacore_bigint.elisa"` gives `BigInt`, a signed integer that grows as needed. It
is used like the numbers built into the language:

```elisa
include "std:elisacore_bigint.elisa"

def factorial(count: u64) -> BigInt can[Abort.Panic, Memory.Allocate]:
    (product * index.BigInt() for index in 1.u64()..<count + 1 with product: BigInt = 1.u64().BigInt())
```

`+`, `-`, `*`, `/`, unary `-` and the comparisons work on two `BigInt`s and leave them unchanged.
Division truncates toward zero, and dividing by zero panics.

## Conversions

- `BigInt(count)` and `count.BigInt()` take an integer of any type.
- `.u64()` and `.i64()` keep the lowest 64 bits of the two's complement, as a written-out
  conversion between two integer types does. `.exact_u64()` and `.exact_i64()` give an optional
  that is null when the number does not fit.
- `.f64()` gives the nearest `f64`, a tie to the even one, and an infinity past the largest.
- `BigInt::from_text("-123")` reads decimal text and `BigInt::from_bytes(bytes)` reads little-endian
  two's complement. Both raise a `BigIntError` for input that spells no number.
- `.text()` and `.bytes()` write them back; `.append_text(&output)` adds the text to an array.

## Methods

`is_zero`, `sign`, `bit_length`, `absolute`, `low_limb`, `compare` and `compare_absolute` tell about
a number. `a.divided(b)` gives the quotient and the remainder, which has the sign of `a`.

An operator allocates its result. A hot loop can reuse storage instead, with the methods that
change their receiver:

| Method | Effect |
|---|---|
| `a.set(number)`, `a.assign(&b)` | `a` becomes a `u64` or `i64`, or a copy of `b` |
| `a.add(&b)`, `a.subtract(&b)` | adds or subtracts `b` |
| `a.add_product(&b, factor)`, `a.subtract_product(&b, factor)` | adds or subtracts `b` times a `u64` |
| `a.multiply(factor)` | multiplies by a `u64` |
| `a.divide(divisor)` | divides by a `u64` and gives the remainder of the magnitude |
| `a.set_product(&b, &c)` | `a` becomes `b * c` |
| `a.set_quotient(&b, &c, &scratch)` | `a` becomes `b / c` |
| `a.set_division(&remainder, &b, &c, &scratch)` | the same, and the remainder is kept |

`scratch` is a `BigInt::DivisionScratch`, made once with `BigInt::division_scratch()`.
