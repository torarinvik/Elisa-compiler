# Elisa on Apple GPUs

Elisa compiles GPU kernels to Metal Shading Language source, the text a
Metal device compiles when the host program loads it. Compiling needs
nothing from Apple; Metal is needed only to run. Compile the
[scale-and-add example](../../examples/gpu_scale_add.elisa) from the
repository root:

```sh
mkdir -p build
scripts/elisac_stage1.sh -emit msl -o build/scale_add.metal examples/gpu_scale_add.elisa
```

## Writing a kernel

The same source compiles for NVIDIA, AMD and Apple GPUs. Include the
standard library's GPU module, mark the function with
`@callconv(gpu_kernel)` and export it under the name the host program will
look up:

```elisa
include "std:gpu.elisa"

@callconv(gpu_kernel)
def scale_add_element(values: mutable f32&, addend: f32&, scale: f32, count: u32) -> void:
    index: u32 = Gpu::thread_in_grid()
    if index < count:
        values[index] <- values[index] * scale + addend[index]

export fn scale_add(values: mutable f32&, addend: f32&, scale: f32, count: u32) -> void = scale_add_element
```

Only the exported entry point becomes a kernel, and only the functions,
structs, enums and constants a kernel reaches are written. A function inside
a module is written as `Module__name`. A module declared inside another is
reached as `Outer::Inner::name`, from the top of the file or from inside
`Outer` as `Inner::name`, and written as `Outer__Inner__name`.

## Enums and `match`

A kernel's choices can be enums, taken apart with `match`:

```elisa
const enum Scaling of u32:
    Damped = 0
    Kept = 1

enum Step:
    Whole
    Scaled(rate: f32)

def rate_of(scaling: Scaling, rate: f32) -> f32:
    match scaling:
        Scaling.Damped: rate * 0.5
        _: rate

def taken(value: f32, step: Step) -> f32:
    match step:
        Step.Whole: value
        Step.Scaled(rate): value * rate
```

A `const enum` is the integer type it names after `of` on every GPU, so it
is the kind to put in a struct the host program fills. In Metal source a
plain `enum` is a 32-bit unsigned ordinal, and each variant of either kind
is a constant written as `Enum__Variant`: a variant with no value of its own
is one more than the variant before it, and the first is zero.
`value.Scaling()` converts an integer to the enum.

An enum with a variant that carries values is a struct in Metal source: the
constant of its variant in the field `variant`, then one field for each
carried value, named `Variant__value`. Such an enum belongs inside the
kernel, since its layout differs between GPUs.

A `match` is written as comparisons with the value it reads once, as a
statement or as a value. Its arms may name a variant and the values it
carries, a literal, a range such as `3..<8`, alternatives joined with `or`,
or `_`, and may carry a guard.

## Reaching GPU features

| Need | Functions |
| --- | --- |
| Where this thread is | `Gpu::thread_in_block`, `Gpu::threads_per_block`, `Gpu::block_in_grid`, `Gpu::blocks_in_grid`, `Gpu::thread_in_grid`, `Gpu::threads_in_grid` |
| Waiting for other threads | `Gpu::block_barrier` |
| Single-precision math | `Gpu::square_root`, `Gpu::absolute`, `Gpu::exponential`, `Gpu::natural_logarithm`, `Gpu::sine`, `Gpu::cosine`, `Gpu::hyperbolic_tangent`, `Gpu::logistic` |

A block is a Metal threadgroup, and the positions describe a launch laid out
along one dimension. `Gpu::block_barrier` is a threadgroup barrier that also
makes each thread's writes to device memory and to the block's shared memory
visible to the rest of its block.

## Memory shared by a block

A `global mutable` of type `BlockShared[T]` lives in the memory each
threadgroup has for its own threads:

```elisa
global mutable partial_sums: BlockShared[array[f32, 256]]
```

Reach it through `.value`, as in `partial_sums.value[index]`. Its contents
are undefined when the threadgroup starts and last until it ends. Metal
gives a threadgroup at most 32 KB of such memory, and every `BlockShared`
global of the program counts toward it in every kernel. `T` may be a
scalar, a struct or a fixed array, `array[T, N]`.

## Fixed-size arrays

A fixed-size array, written `f32[8]` or `array[f32, 8]`, is Metal's
`array<float, 8>`. It lives in the thread's own memory and is copied when
it is passed or returned, so it can be a local, a parameter or a function's
result. Its length is a whole number the writer works out from integer
literals and constants, with `+`, `-`, `*`, `/`, `%`, `<<`, `>>`, `&`, `|`
and `^` between them, as in `f32[LOADS]` or `f32[LOADS * 2]`, and is
written as that number. Inside a generic function the length may also be
one of its value parameters, as in `f32[N]`, or `+`, `-`, `*`, `/` and `%`
between them and such numbers, as in `f32[SIZE * FEATURES]`. It is then
written as that arithmetic, `array<float, (SIZE * FEATURES)>`, whose value
each instance of the template fixes (see below). An array literal such as `[0.0, 0.0]` is written as a
brace initialiser, `{0.0f, 0.0f}`, and each element takes the array's
element type.

A counted loop with constant bounds that runs at most 32 times and indexes
such an array with its counter is written after `#pragma unroll`, so Metal's
compiler unrolls it in full. Every index into the array is then a constant,
which lets the array stay in the thread's registers, as on [NVIDIA
GPUs](nvidia.md#arrays-a-thread-holds). A loop from a constant up to a value
parameter or arithmetic on it, `0..<N` or `0..<(2 * N)`, whose counter
indexes such an array is marked the same way: the template does not know how often it runs, but each
instance does, and Metal's compiler unrolls it there. Keep such a value
small, as the other targets unroll only loops of at most 32 runs.

Metal's compiler leaves a marked loop a loop when it holds another loop, so
the writer writes such a loop out itself: one copy of its body for each run,
each in a scope of its own where the counter is a constant, and the loops
inside stay marked. A loop bounded by a value parameter gets a copy for each
of its first 32 runs, each taken only where its run is within the bound,
which each instance settles as it compiles, and a loop after them takes any
runs past those. A loop whose body holds a `break` or `continue` stays a
marked loop.

An index into a buffer that adds the counter of a loop that unrolls to a
base, such as `values[row + step.u32()]`, adds the two in 64 bits. Overflow
is an error in Elisa, not a wrap, and only a sum that cannot wrap lets
Metal's compiler see that the unrolled reads at `row`, `row + 1`, `row + 2`
and `row + 3` are neighbours in memory and join them into one wide read.
Any other index keeps its 32 bits, which take fewer registers, and so does
every index under `-foverflow=wrap`, which asks for the wrap.

## Generic structs and functions

A generic struct is a Metal template, and each type that uses it names its
type arguments, so `Pair[f32]` is `Pair<float>`:

```elisa
struct Pair[T]:
    first: T
    second: T

def larger[T](pair: Pair[T]) -> T:
    pair.first if pair.first > pair.second else pair.second
```

```metal
template <typename T>
struct Pair {
    T first;
    T second;
};
```

A generic function is a template too. A call that names its type
arguments, `larger[u32](whole)`, is written with them, `larger<uint>(...)`.
A call that names none leaves them to Metal's compiler, which works each
one out from the arguments, so a type parameter that no parameter's type
names, such as `Tag` of `def tagged[Tag](value: f32) -> f32`, must be named
in the call.

A parameter that is a value, such as `N` of `[N: usize]`, is a value of the
template, and a call names it as it names a type, with a whole number, a
constant, or a value parameter of the template it is written in:

```elisa
def summed[N: usize](values: f32&, first: u32) -> f32:
    held: mutable f32[N] = []
    for item in 0..<N |held|:
        held[item] <- values[first + item.u32()]
    for item in 0..<N |total: f32 = 0.0| -> total:
        total <- total + held[item]
```

```metal
template <ulong N>
static float summed(const device float * values, uint first, ElisaLaunch elisa_launch) {
array<float, N> held = {};
...
```

`summed[4](values, first)` is `summed<4>(values, first, ...)`, and
`summed[N](values, first)` inside another template over `N` is
`summed<N>(values, first, ...)`.

## Half precision

An `f16` ([half precision](../language/numbers_and_platforms/half-precision.md)) is Metal's
`half`, a buffer of them is a `device half *`, and `.f16()` is a conversion
to `half`, which rounds to the nearest one, ties to even. A float literal
takes the type of the float it meets, as everywhere in Elisa: beside an
`f16`, assigned to one, passed for one, returned as one or carried by a
variant for one, it is written as the exact `half` it rounds to, such as
`0.0999755859375h` for `0.1`. A `match` that is a value hands the type it
meets to the value of each arm. Anywhere else it is a `float`. In a program
that uses `f16`, a float literal whose type the writer cannot tell from the
declarations it reads is refused, since it might be either:

```elisa
limit = 0.5    # refused beside f16 values: give it a type, `limit: f16 = 0.5`
```

A local declared without a type, `index = Gpu::thread_in_grid()`, is
written with `auto`, so Metal's compiler gives it the type of its value.

A name declared more than once in a function, such as an accumulator
`|scale: f32 = 1.0|` in two loops, has the type its declarations agree on.
Where they give it different types, or one has none, give the literal's
other operand a name of its own. A local declared inside a `match` arm
counts as a declaration too, and so does a value an arm's pattern names,
which has no declared type.

## Loading a kernel

Compile the source with `newLibraryWithSource:options:error:`, find the
kernel with `newFunctionWithName:` and make its pipeline with
`newComputePipelineStateWithFunction:error:`.

Parameter number `n` of the kernel, counted from zero, is bound at buffer
index `n`:

- A reference such as `mutable f32&` is the buffer itself. Bind it with
  `setBuffer:offset:atIndex:`.
- A scalar or a struct is read from the start of its buffer. Pass it with
  `setBytes:length:atIndex:`, a struct as a C struct with the same fields in
  the same order.

Launch whole threadgroups: give `dispatchThreadgroups:threadsPerThreadgroup:`
the number of blocks, or round the thread count of `dispatchThreads:` up to
a multiple of the threadgroup's size. Metal shrinks a threadgroup that
hangs over the end of the launch and tells its threads the smaller size, so
`Gpu::threads_per_block` and `Gpu::thread_in_grid` would not describe the
launch there. A kernel leaves the threads past its last element idle, as
the example does.

## Limits

- Metal has no double precision, so `f64` is refused.
- A `match` arm that takes a struct or a tuple apart is refused, and so is
  a guard on an arm that names the values its variant carries. Values of an
  enum with carried values are told apart with `match`, not with `==`.
- A `break` or `continue` that names a labelled loop around the innermost
  one, as `break 'rows` from a loop inside `'rows`, is refused: Metal leaves
  only the innermost loop and has no `goto`. One that names the innermost
  loop is written as a plain `break` or `continue`.
- The standard library's atomic types, `AtomicCell[T]` and
  `AtomicSlot[T]`, are refused, and so is any call that passes one, such as
  `Gpu::grid_barrier`: their operations would be plain reads and writes in
  Metal source, which race.
- A kernel must not reach the Elisa runtime: allocation, `region` blocks,
  panics and console output have no GPU implementation. Overflow and bounds
  are not checked in Metal source.
- An extern or intrinsic outside the GPU module is refused by name.
- Each refusal names the file and line of the construct, as
  ``kernels.elisa:12: error: -emit msl cannot express the type `f64` ``, the
  included file's own name and line where the construct is written there.
  A construct the writer meets twice, such as a kernel's parameter type, is
  reported once.
- A refused program leaves the output file empty.
