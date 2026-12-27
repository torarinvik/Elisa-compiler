# Calling Elisa from C

An `export fn` gives an Elisa function a C name. The function after `=` is
the implementation; the exported signature must match it:

```elisa
def total(values: view[f32]) -> f32:
    for value in values |sum: f32 = 0.0| -> sum:
        sum <- sum + value

def scale(values: mutable view[f32], factor: f32) -> void:
    for index in 0..<values.len:
        values[index] <- values[index] * factor

export fn sum_values(values: view[f32]) -> f32 = total
export fn scale_values(values: mutable view[f32], factor: f32) -> void = scale
```

The implementation gets what C passes, as it is. `= total(values)` with the parameters of the export
means the same as `= total`. Anything else behind the name, such as `= total(values) + 1.0` or another
argument, is refused: write a function that does it, and export that one. The types have to be the
same, including `mutable` and `?`, because C relies on what the header says.

Compile the object and its header, then link the object with the runtime:

```sh
scripts/elisac_stage1.sh -emit obj -o views.o -header views.h views.elisa
clang caller.c views.o build/runtime/elisacore_runtime.o -o caller
```

`-header FILE` checks the program once for both. `-emit header -o FILE` writes the same header
without the object. A program that is refused, or that exports a type for which C has no form,
gets neither.

C compilers for Linux and the BSDs make programs that the system may load at any address,
unless `-no-pie` asks for a fixed one; the object fits both. A shared library needs an object
made for it: see [From Python with ctypes](#from-python-with-ctypes).

## Names that C has too

A function without an export or a `@link_name` belongs to its own object. It may go by the name
of a C function, such as `pow`, `read` or `index`: an `extern` of that name in the same file, and
the C code it is linked with, still reach C's. In the object it is called `def.pow`, which a
debugger or `nm` shows.

Another object compiled from Elisa then does not find such a function either: its
`extern read(...)` is C's. Export the function, or give it a name that C does not have.

`export fn pow(...) = ...` and `@link_name("pow")` on a definition do define C's symbol, for the
whole program. An `extern` of that symbol then refers to the definition and must have its
signature. Exporting one function under the name of another is refused: `exported symbol "pow"
collides with existing func`.

## Exports that only Elisa can call

An `export fn` that takes or returns a protocol's package by value, such as `dyn Reader`,
`view[dyn Reader]` or a struct with one, is for other objects of Elisa
([protocol parameters](../language/types_and_control_flow/protocol-parameters.md#functions-of-another-object)).
C has no form for the table of methods in it, so the generated header leaves the function out and
says so:

```c
// push_once is left out: it passes a protocol's package, which only Elisa can.
```

Such a function never takes the place of C's. Exported as `read`, it is `def.read` in the object,
and an `extern read(reader: dyn Reader, ...)` of another object of Elisa refers to that one.

A reference to a struct that holds a package is a pointer in C like any other. The header
declares the struct without its fields, so C can keep the address and pass it on.

## Parameters

Scalars and references are passed as in C: an `f32` is a `float`, an `i64`
an `int64_t`, a `T&` a pointer. A struct declared `layout(c)` and exported
with `export type` is passed by value, exactly as the target's C compiler
passes it; [a few kinds](../language/numbers_and_platforms/integer-types-and-c-abi.md#structs-by-value)
are refused.

A reference that is not `mutable` is a pointer to `const` in the header, as a
parameter, a result, a struct's field or in a callback: `u64&` is
`const uint64_t *`, and `mutable u64&` is `uint64_t *`. A `void&` and a pointer
to a pointer never get a `const`.

The header names each integer by the type as it is written, also behind a
pointer, in an array or under an alias: a `u64` is a `uint64_t`, a `usize` a
`uintptr_t` and an `isize` an `intptr_t`. Where these are different types of
one width, as on macOS, C takes a pointer to one for no other. A const enum is
the integer that it is declared `of`.

A `view[T]` or `mutable view[T]` parameter is two C parameters in its place:
a pointer to the first element, then the number of elements as a `size_t`.
A read-only view is a `const` pointer. The header above declares:

```c
float sum_values(const float *arg0, size_t arg0_len);
void scale_values(float *arg0, size_t arg0_len, float arg1);
```

The pointer and the length are separate parameters, so they take registers
and stack slots exactly as a C pointer and a `size_t` do, however many
parameters come before them. The caller keeps the memory; the view borrows
it for the call only.

A function whose result or argument keeps what C gives says so with a
[region parameter](../language/memory_and_ownership/regions.md#what-a-holder-keeps-of-a-caller-outside-elisa),
as in `def bind[@r](weight: f32& @r) -> Bound[r]`. The header repeats it above the
prototype, since only the C program can see to it:

```c
// What arg0 points to must outlive the result, which refers to it.
Bound bound_bind(const float *arg0);
```

An exported function may grow a container only in a value that owns the region
the container lives in ([owned regions](../language/memory_and_ownership/regions.md#a-region-that-a-value-owns)).
The memory an export allocates otherwise ends with the call, so growing a
plain `mutable darray[T]&`, or a struct that holds one, is refused.

A view cannot be an export's result, since C has no view type. Fill a
`mutable view[T]` parameter the caller passes instead. The compiler says so:

```text
export func "first_value" cannot return a view: C has no view type; fill a mutable view parameter the caller passes instead
```

A callback, such as `fn(mutable void&, i64, f64&) -> void`, is a C function pointer. Its
parameters and result are spelled as an exported function's are:

```c
int64_t visit_callback(void (*arg0)(void *arg0, int64_t arg1, const double *arg2), void *arg1, const double *arg2);
```

The C function that is passed must have exactly these types, with every `const`.

A callback may take and return a struct by value, under the same rules as an exported function.
It cannot be fallible, and it cannot take a view; the header is refused then. Pass a pointer and a
length instead of a view.

## From Python with ctypes

Compile the object as position-independent code and link it into a shared
library, then declare each view as a pointer and a `c_size_t`:

```sh
ELISA_STAGE1_PIC=1 scripts/elisac_stage1.sh -emit obj -o views.o views.elisa
clang -shared views.o build/runtime/elisacore_runtime.o -o libviews.so
```

```python
import ctypes

library = ctypes.CDLL("./libviews.so")
library.sum_values.argtypes = [ctypes.POINTER(ctypes.c_float), ctypes.c_size_t]
library.sum_values.restype = ctypes.c_float
values = (ctypes.c_float * 3)(1.5, 2.0, 4.0)
print(library.sum_values(values, 3))  # 7.5
```

For a module Python imports directly, with NumPy arrays as views, see
[Python extensions](python.md).
