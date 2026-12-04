# Half precision: `f16`

`f16` is a 16-bit floating-point number, the IEEE 754 *binary16* format. It
holds half as many bytes as an `f32`, which is why GPU libraries store large
matrices in it, but it is far less precise:

| | `f16` | `f32` |
| --- | --- | --- |
| Size | 2 bytes | 4 bytes |
| Significant decimal digits | about 3 | about 7 |
| Largest finite value | 65504 | about 3.4 × 10^38 |
| Smallest positive value | 2^-24, about 6 × 10^-8 | about 1.4 × 10^-45 |

Between 1024 and 2048 the `f16` values are the whole numbers; between 2048
and 4096 only the even ones. A tenth is stored as 0.0999755859375.

## Writing it

`f16` works like `f32` everywhere a scalar type can appear: in values,
struct fields, fixed arrays, references and buffers.

```elisa
struct Widening:
    count: u32
    factor: f16

def narrow(source: f32&, destination: mutable f16&, index: u32, scale: f32) -> void:
    destination[index] <- (source[index] * scale).f16()

def tenth(value: f16) -> f16:
    value * 0.1
```

- `.f16()` converts an `f32`, an `f64` or an integer to the nearest `f16`.
- `.f32()`, `.f64()` and the integer conversions such as `.i32()` convert an
  `f16` back. Widening to `f32` or `f64` is exact; an integer conversion
  drops the fraction.
- `+`, `-`, `*`, `/` and the comparisons work on two `f16` values, and
  every result is rounded to an `f16`. `%` is for integers only, as for
  every float type.
- A float literal takes the type of the float it meets. In `value * 0.1`
  with `value: f16`, the literal is the `f16` nearest a tenth, and so is the
  literal in `limit: f16 = 0.1` or in a constant `const LIMIT: f16 = 0.1`.
  There is no `f16` literal suffix such as `0.1f16`.
- Beside a wider float an `f16` widens: `half + single` is an `f32`. Beside
  an integer the integer becomes an `f16`.

## Rounding

Every conversion to `f16` rounds to the nearest `f16`, and a value exactly
halfway between two of them goes to the one whose last binary digit is 0
("ties to even"): 2049 becomes 2048, and 2051 becomes 2052. A value whose
size is 65520 or more becomes an infinity, and one smaller than 2^-25 becomes
zero. Values between those small limits and 2^-14 keep fewer digits
("subnormal" values): 10^-7 becomes 1.1920928955078125 × 10^-7.

An `f64` converts to `f16` directly, never through an `f32`, so it is rounded
once. Arithmetic on two `f16` values gives the same result as computing it
exactly and rounding once.

## Contracts

The compilers do not prove facts about floating-point values, so a contract
such as `requires value > 0.0` on an `f16` stays an unproven assumption,
exactly as on an `f32`.

## Crossing out of a program

- **C.** A scalar `f16` parameter or result of an `export fn` is C's
  `_Float16`, and the C header names it so. A struct or array that holds an
  `f16` cannot be exported to C code on a CPU or to WebAssembly: both
  compilers refuse the export by name. Keep such data behind a function that
  takes or returns scalars.
- **GPU kernels.** A kernel may take buffers of `f16` and structs with `f16`
  fields. See [NVIDIA](../../interop/nvidia.md), [AMD](../../interop/amd.md) and
  [Apple](../../interop/apple.md).
- **Python.** A Python extension has no conversion for `f16` and refuses a
  function that takes or returns one.
- **WebAssembly.** An export cannot take or return an `f16`, but a module may
  use `f16` inside. See [WebAssembly](../../interop/wasm.md).

Validation: `bash test/differential/run_differential.sh` compares both
compilers on `test/differential/cases/numbers_and_casts/f16_round_trip.elisa`, and
`bash test/parity/backend_and_llvm/values_and_layout/half_float_boundaries_smoke.sh` checks the C, Python and
WebAssembly boundaries.
