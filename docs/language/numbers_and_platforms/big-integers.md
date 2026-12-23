# Integers of any size

`include "std:elisacore_bigint.elisa"` gives `BigInt`, a signed integer that grows as needed. It
is used like the integers built into the language:

```elisa
include "std:elisacore_bigint.elisa"

def factorial(count: u64) -> BigInt can[Abort.Panic, Memory.Allocate]:
    (product * factor for factor in 1.u64()..<count + 1 with product: BigInt = BigInt(1))
```

`+`, `-`, `*`, `/`, `%`, `&`, `|`, `^` and the comparisons take a `BigInt` on both sides, or an
integer variable or literal on either side: `total == 0`, `3 * total`, `100 - total`. Through a
`BigInt&` they read the number it leads to. `<<` and `>>` take a count, and unary `-` and `~` work
too. No comparison allocates, and none makes a `BigInt` of the integer beside it. An operator
leaves its operands unchanged. Division truncates toward zero, and `%` gives the remainder with the
sign of the left side, as for the other integers. Dividing by zero panics.

`total += value` and its kin `-=`, `*=`, `/=` and `%=` change `total` in its own storage. `&=`,
`|=`, `^=`, `<<=` and `>>=` give `total` a new value. A parameter `total: mutable BigInt&`, a
field and an element take them as well, and so does `total *= total`.

A literal stands for an `i64`, or for a `u64` when it is too large for one. A longer number comes
from text. A variable never becomes a `BigInt` unasked: write `BigInt(count)` to initialize or pass
one.

## Conversions

- `BigInt(count)` and `count.BigInt()` take an integer of any type, a `bool`, or an `f64`, whose
  fraction is dropped. An `f64` that is not finite panics.
- `.u8()` to `.i64()` keep the bits that fit, of the two's complement, as a written-out conversion
  between two integer types does. `.exact_u8()` to `.exact_i64()` give an optional that is null
  when the number does not fit.
- `.f64()` gives the nearest `f64`, a tie to the even one, and an infinity past the largest.
- `BigInt::from_text("-123")` reads decimal text, and hexadecimal or binary text after `0x` or
  `0b`. Other text raises `BigIntError.Text`.
- `.text()` gives the decimal text, also for an f-string as `f"{total.text()}"`, and
  `.append_text(&output)` adds it to an array. With `include "std:elisacore_bigint_text.elisa"`,
  `print(number)` and `number.cstr()` work too.
- `BigInt::from_bytes(bytes)` and `.bytes()` use the two's complement with the least significant
  byte first; `from_big_endian_bytes` and `big_endian_bytes` use the other order.

## Bits

A `BigInt` acts as its two's complement with the sign repeated without end, so `number >> 1`
rounds down. `a.bit(index)` tests one bit, `a.bit_length()` counts the binary digits of the
magnitude, and `a.trailing_zeros()` counts the zeros below the lowest set bit.

## Keys

A `BigInt` can be the key of a `dict` and an element of a `set`, as any struct can that implements
`Eq` and `Hash`.

## Number functions

`abs`, `min` and `max`, which take an integer beside a `BigInt` too, `pow(base, exponent)`, `gcd`,
`lcm`, `integer_square_root`, `pow_modulo(base, exponent, modulus)`, and
`inverse_modulo(value, modulus)`, which is null when there is no inverse. `divided(a, b)` gives the
quotient and the remainder together. A program can declare C's `pow` and `abs` beside them, and a
call picks [by its arguments](../types_and_control_flow/function-overloads.md#a-function-and-an-extern-of-one-name).

## In a hot loop

An operator allocates its result. These forms change a number and reuse its storage:

| Form | Effect |
|---|---|
| `a.assign(b)` | `a` becomes a `u64` or an `i64`, or a copy of `&b` |
| `a.add_product(&b, factor)`, `a.subtract_product(&b, factor)` | adds or subtracts `b` times a `u64` |
| `a.divide(divisor)` | divides by a `u64` and gives the remainder of the magnitude |
| `a.set_product(&b, &c)` | `a` becomes `b * c` |
| `a.set_quotient(&b, &c, &scratch)` | `a` becomes `b / c` |
| `a.set_division(&remainder, &b, &c, &scratch)` | the same, and the remainder is kept |

`scratch` is a `BigInt::DivisionScratch`, made once with `BigInt::division_scratch()`.
