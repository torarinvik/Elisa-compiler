# Integer widths and C bindings

Elisa `int` is a signed pointer-sized integer, like `isize`. It is **not C `int`**.

| Elisa type | 64-bit target | wasm32 / 32-bit target |
| --- | --- | --- |
| `int`, `isize` | 64 bits | 32 bits |
| `usize`, `uintptr` | 64 bits | 32 bits |
| `i32`, `u32` | 32 bits | 32 bits |
| `i64`, `u64` | 64 bits | 64 bits |

`int`, `isize` and `i64` are three separate types, even where they have the same
width. The index of a range loop such as `for index in 0..<4` is an `int`
whenever both ends of the range are plain numbers. If a range end has a declared
type, the index takes that type instead: with `count: i64`, the index of
`for index in 0..<count` is an `i64`.

A bound of a range or a slice, and an index, may be of any integer type without a conversion,
since its value is what counts: `for index in first..<values.count` takes a `usize` end beside an
`i64` start. The index keeps the type of the first bound that has one. It is never given an end
that is cut to that type:

- An open end is no value of the range, so `0.u8()..<256` has all 256 rounds, and `first..>-1`
  counts an unsigned index down to 0. With a step, the last value that is reached counts.
- If the range has a value that the index cannot hold, as `0.u8()..<257` does, the program ends
  before the first round. So it does for a first bound that does not fit.
- A range that its values make empty has no rounds, as `start..<-1` for a `usize` start.
- A slice bound past the end of the sequence counts as the end, however large it is.

Stage0 cuts such a bound to the type of the index.

This matters for a user `__cast__` hook, which only applies to the exact type it
names. A hook declared as `__cast__(value: i64) -> i64` runs for `count.i64()`
but not for `index.i64()` when `index` is an `int`.

An integer literal takes the type of the place it is written in. One that does not fit there is an
error, as is constant arithmetic whose result does not fit:

```text
check.elisa:5:11-21: integer literal 4294967301 does not fit in i32
```

This holds for every width up to `i128` and `u128`, in decimal and in hexadecimal. A name without
a type holds its literal as an `i64`: `limit = 9223372036854775808` is refused, and
`limit: u64 = 9223372036854775808` is not. The conditions of a `static if` and the patterns of a
`match` compare such numbers with all their digits. A member of a `const enum` has 64 bits.

A literal also takes the type of the value it is computed or compared with: `value + 5000000000`
and `value == 5000000000` are refused when `value` is an `i32`. Beside `&`, `|` and `^` a literal
may fill the width whatever its sign, as in `value & 0xFFFFFFFF`, because no bit of it is lost.
The count of a shift takes no type from the value it shifts.

A conversion that is written out, such as `4294967301.i32()`, keeps only the bits that fit.

Integers of different types can be compared as they are
([comparing integers](comparing-integers.md)).

On wasm32 the same rule applies to the 32-bit `int`, `isize` and `usize`:

```text
count.elisa:2:22-41: integer literal 9223372036854775807 does not fit in int, which is 32 bits wide on this target; use a wider type such as i64
```

Give the place a wider type. For a range loop, type one end: `for index in 0.i64()..<9223372036854775807`
counts in `i64` on every target.

Both compilers use these widths. Use explicit-width types for file formats,
network protocols, or values that must have the same width across targets.
On wasm32, generated JavaScript/TypeScript bindings expose `int` as `number`;
`i64` and `u64` remain `bigint`.

C declarations must match the target C ABI, including arguments, return values,
struct fields, callback signatures, and pointed-to values. On supported targets,
C `int` and `unsigned int` are 32-bit even when pointers are 64-bit:

```elisa
extern close(fd: i32) -> i32
extern read(fd: i32, buffer: u8&, count: usize) -> isize
extern strcmp(left: u8&, right: u8&) -> i32
```

A C return of `-1` must first be received as `i32`; conversion to Elisa `int`
then sign-extends correctly. Declaring that return as `int` on a 64-bit target
can read an unspecified or zero-extended upper half instead.

C `size_t` maps to `usize`, and POSIX `ssize_t` maps to `isize`. C `long` is
32-bit on Windows, but pointer-sized on the supported POSIX targets: do not
use one unconditional `int` or `i64` declaration for it across those platforms.
Windows `DWORD` maps to `u32`, and Windows `BOOL` maps to `i32`, not Elisa `bool`.

An `extern` in an Elisa `.elisai` interface may describe another Elisa function.
Such declarations must retain that function's Elisa signature; they are not
all C bindings.

Validation: `bash test/parity/backend_and_llvm/extern_abi/int_c_abi_smoke.sh` runs native and wasm32 probes
against both compilers, including signed C returns and generated JS bindings.
`bash test/parity/webassembly_and_gpu/webassembly/wasm32_literal_width_smoke.sh` checks the literals on wasm32, and
`bash test/parity/semantic_analysis/branch_checks/literal_width_smoke.sh` those of sized integers on this machine.

## Structs by value

A struct declared `layout(c)` may be passed to a C function, returned by one, and appear in a
function type whose function is in C:

```elisa
struct Point layout(c):
    x: f64
    y: f64

extern c_distance(first: Point, second: Point) -> f64
extern c_nearest(points: view[Point], to: Point) -> Point
```

It travels as the C compiler of the target passes it: in registers, on the stack or through a
pointer to a copy, whichever the platform's rules say for its size, its fields and the arguments
before it. The same rules serve calls of an `extern`, exported functions, and
[functions as values](#c-functions-as-values) in both directions.

| Target | A struct of up to 16 bytes | A larger one |
| --- | --- | --- |
| x86-64, except Windows | by its fields, in integer and floating point registers | a copy on the stack |
| ARM64 | in integer registers, or floating point ones if it has up to four fields of one such type | a pointer to a copy |
| x86-64 Windows | 1, 2, 4 or 8 bytes in an integer register, other sizes through a pointer to a copy | a pointer to a copy |

On ARM64 up to four `f64` travel in registers too, although they fill 32 bytes. The rule for
Windows is compiled but has not been run there.

What the compiler cannot pass as C does, it refuses when something calls the function, exports it
or makes a value of it, instead of handing over other bytes:

- a struct aligned to more than 8 bytes, such as one with `@align(32)`;
- a struct that holds an `f16`, outside a GPU kernel;
- a struct in a call of a variadic `extern`.

```text
declined 1: take_wide (an aggregate aligned to more than 8 bytes has no C ABI here: pass a reference to it)
```

A `view[T]` is a pointer and a `usize`, two C parameters in its place, in an `extern`, an export and a
function type alike. Elisa has no `long double`, no vectors and no unions to pass.

Validation: `bash test/parity/backend_and_llvm/extern_abi/random_signatures_smoke.sh` calls C functions,
compiled by clang, in every direction, with random structs, numbers and views, and
`bash test/parity/backend_and_llvm/extern_abi/struct_refusals_smoke.sh` checks the refusals.

## C functions as values

An `extern` function can be used like any other function value: passed as an
argument, stored in a struct, or handed to C as a callback. A direct call always
calls the C function itself.

```elisa
extern c_add_one(value: i32) -> i32

def apply(action: fn(i32) -> i32, value: i32) -> i32:
    action(value)

result = apply(c_add_one, 1)
```

A C function can also return one. Write the function type as the result of the
`extern`; the value is then used like any other:

```elisa
extern c_choose(which: i32) -> fn(i32) -> i32

chosen = c_choose(0)
first = chosen(5)
second = apply(c_choose(1), 5)
```

The value of `c_add_one` is the address of the C function, as in C. A lambda has no such
address: it is a *closure*, a pair of code and captured values, and its function value is a
marked pointer to that pair. The mark is a bit that no function has in its address:

- On 64-bit ARM the lowest bit, as its instructions lie at multiples of four.
- On x86-64 the highest bit, which no address of a program has. The closure's address is
  stored shifted right by one. A C compiler may start an x86 function at any address.
- On WebAssembly the highest bit too. A function has no address there; its value is its
  index in the module's function table: 1, 2, 3 and so on.

A 32-bit x86 program uses every bit of an address, so there the mark is the lowest bit and
the value of `c_add_one` is the address of a small *forwarder*, a function that does nothing
but jump to `c_add_one` and that starts at an even address. On 32-bit ARM the mark is the
lowest bit as well; a pointer to Thumb code has that bit set, so C functions that a program
uses as values must be compiled with `-marm`.

What this means for a program:

- Two values of one C function compare equal, also when separately compiled
  objects of one program or library made them.
- C code can call and compare a function pointer that it got from Elisa when it stands for a
  function declared with `def` or `extern`; on 32-bit x86 it must not compare one with the
  address of its own function. A closure is no pointer that C can call: C can only keep it
  and hand it back.
- Every signature works, including a variadic one.
- A function pointer that *C* gives to Elisa, as an argument, a result or in a struct field,
  is used as it is. **On 32-bit x86** one that leads to an odd address is taken for a closure,
  and the call crashes. GCC and Clang place functions there when they do not align them, as
  GCC does at `-O0` and `-Os`. Compile that C code with `-falign-functions=2`, or receive the
  pointer as a raw one and call it with `call_as`, which does not look at the bit.
- Objects made by this compiler and by the bootstrap compiler Stage0 can be linked into one
  program, but on x86-64 they cannot hand each other function values that may be closures,
  since Stage0 marks a closure in the lowest bit there, and their values of one C function
  differ.

Validation: `bash test/parity/backend_and_llvm/export_abi/extern_function_values_smoke.sh`,
`bash test/parity/backend_and_llvm/export_abi/extern_function_results_smoke.sh`, and
`bash test/parity/webassembly_and_gpu/webassembly/wasm32_function_values_smoke.sh` for WebAssembly.
