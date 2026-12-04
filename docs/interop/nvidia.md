# Elisa on NVIDIA GPUs

Elisa compiles GPU kernels to PTX, the text form of GPU code that the CUDA
driver loads at run time. No CUDA toolkit is needed to compile; an NVIDIA
driver is needed to run. Compile the
[scale-and-add example](../../examples/gpu_scale_add.elisa) from the
repository root:

```sh
mkdir -p build
scripts/elisac_stage1.sh -O2 -mcpu=sm_80 -emit ptx -o build/scale_add.ptx examples/gpu_scale_add.elisa
```

`-emit ptx` selects the `nvptx64-nvidia-cuda` target by itself. `-mcpu` names
the oldest GPU generation the kernel must run on, such as `sm_80` for the
A100; without it LLVM picks its own default.

## Writing a kernel

The same source compiles for NVIDIA and [AMD](amd.md) GPUs. Include the
standard library's GPU module, mark the function with `@callconv(gpu_kernel)`
and export it under the name the host program will look up:

```elisa
include "std:gpu.elisa"

@callconv(gpu_kernel)
def scale_add_element(values: mutable f32&, addend: f32&, scale: f32, count: u32) -> void:
    index: u32 = Gpu::thread_in_grid()
    if index < count:
        values[index] <- values[index] * scale + addend[index]

export fn scale_add(values: mutable f32&, addend: f32&, scale: f32, count: u32) -> void = scale_add_element
```

Only the exported entry point becomes a kernel. The marked function itself
stays an ordinary function, so other GPU code can call it. A kernel returns
`void`. `@callconv(ptx_kernel)` marks a kernel for NVIDIA GPUs only, and
`std:gpu_nvidia.elisa` is the GPU module's earlier name. On any target that
is not a GPU the markers do nothing, and the module's functions describe a
launch of a single thread.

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
is the kind to put in a struct the host program fills. A plain `enum`, and
one whose variants carry values, belong inside the kernel: their layout is
the compiler's own. A `match` is a statement or a value. Its arms may name a
variant and the values it carries, a literal, a range such as `3..<8`,
alternatives joined with `or`, or `_`, and may carry a guard. It compiles to
comparisons and branches and calls nothing.

## Reaching GPU features

The standard library's GPU module wraps what a kernel asks of the device.
Include it with the `std:` prefix, which names this installation's standard
library from any project:

```elisa
include "std:gpu.elisa"

@callconv(gpu_kernel)
def squash_element(values: mutable f32&, count: u32) -> void:
    index: u32 = Gpu::thread_in_grid()
    if index < count:
        values[index] <- Gpu::hyperbolic_tangent(values[index])
```

| Need | Functions |
| --- | --- |
| Where this thread is | `Gpu::thread_in_block`, `Gpu::threads_per_block`, `Gpu::block_in_grid`, `Gpu::blocks_in_grid`, `Gpu::thread_in_grid`, `Gpu::threads_in_grid` |
| Waiting for other threads | `Gpu::block_barrier`, `Gpu::grid_barrier` |
| Single-precision math | `Gpu::square_root`, `Gpu::absolute`, `Gpu::exponential`, `Gpu::natural_logarithm`, `Gpu::sine`, `Gpu::cosine`, `Gpu::hyperbolic_tangent`, `Gpu::logistic` |

The positions describe a launch laid out along one dimension. The math
functions other than the square root and the absolute value use the GPU's
approximate instructions, accurate to a few units in the last place.

`Gpu::grid_barrier` holds every thread of the launch, so every block must be
running at once. Launch such a kernel with `cuLaunchCooperativeKernel`, which
refuses a grid too large for that, and pass a zeroed `AtomicCell[i64]` on the
device for the barrier to count arrivals in.

Anything the module does not wrap is an LLVM intrinsic, declared like any
other:

```elisa
@intrinsic("llvm.nvvm.read.ptx.sreg.tid.y")
extern thread_row_in_block() -> i32
```

`tid`, `ntid`, `ctaid` and `nctaid` give the thread's index in its block, the
block size, the block's index in the grid and the grid size, each with `.x`,
`.y` and `.z` forms.

Such an intrinsic exists only on the GPU. A build of the same source for any
other target, such as a host object, stops with an error that names each
`llvm.nvvm.` intrinsic it calls; `-emit llvm` still writes the calls as they
are.

## Memory shared by a block

A `global mutable` of type `BlockShared[T]` lives in block-shared memory:
each block of a launch gets its own copy, visible to all of its threads.

```elisa
global mutable partial_sums: BlockShared[array[f32, 256]]

def leave_partial_sum(sum: f32) -> void can[Global.Write]:
    can Global.Write:
        partial_sums.value[Gpu::thread_in_block()] <- sum
```

The memory starts with no defined contents and lasts until the block ends.
Its size counts toward the block's shared-memory limit. On any other target a
`BlockShared` global is an ordinary global.

The array's length can be a constant rather than a literal, such as
`array[f32, VALUES]` with `const VALUES: u32 = 256` declared beside it.

## Half precision

A kernel may read and write buffers of `f16`, a 16-bit float
([half precision](../language/numbers_and_platforms/half-precision.md)). `.f16()` becomes one
`cvt.rn.f16.f32` instruction, which rounds to the nearest `f16`, ties to
even; `.f32()` becomes `cvt.f32.f16`, and a store of an `f16` writes 16
bits. From `-mcpu=sm_53` on, arithmetic on two `f16` values is `f16`
arithmetic such as `mul.rn.f16`; before it, each operation is computed in
`f32` and rounded back, which gives the same results. A struct parameter
with `f16` fields is laid out as a C struct with `_Float16` fields.

```elisa
def narrow(source: f32&, destination: mutable f16&, index: u32, scale: f32) -> void:
    destination[index] <- (source[index] * scale).f16()
```

## Arrays a thread holds

A fixed-size array, such as a local `f32[8]`, stays in the thread's
registers only where every index into it is a constant. An index the program
computes puts the array in the thread's local memory, which is much slower.
So a counted loop is unrolled in full when its bounds are constants, it runs
at most 32 times, and its counter indexes such an array:

```elisa
rates: f32[LOADS] = loaded(tape, line)
sum: f32 = for ahead in 0..<LOADS |total: f32 = 0.0| -> total:
    total <- total + rates[ahead]
```

Unrolled, `rates[ahead]` becomes `rates[0]`, `rates[1]` and so on. A loop
that runs more often, whose bounds are known only when it runs, or that
indexes only memory outside the thread stays a loop.

## Loading a kernel

Pass the PTX text to `cuModuleLoadData`, find the kernel with
`cuModuleGetFunction`, and start it with `cuLaunchKernel`. Scalars and
pointers are passed as in C. A `view[T]` parameter is two parameters, a
pointer to its first element and the number of elements as a 64-bit
unsigned integer, as for an [exported C function](c.md). A struct parameter
is passed by value: the host passes a C struct with the same fields in the
same order.

## Sharing memory between threads

The standard library's atomic cells work in a kernel. The GPU module includes
them; without it, include them directly:

```elisa
include "std:elisacore_runtime_atomics.elisa"

def announce(arrivals: mutable AtomicCell[i64]&) -> void can[Atomics.Rmw]:
    _ = atomic_fetch_add_acqrel(arrivals, 1)
```

On a GPU these order against the other threads of the same device, not
against the host or other devices.

The compiler turns the standard library's atomic operations into atomic
instructions, whether the library is the installed one or a copy kept in a
directory of the same name elsewhere.

## Limits

- A kernel must not reach the Elisa runtime. Allocation, `region` blocks,
  panics with messages and console output have no GPU implementation, so
  the compiler refuses the kernel and names the functions it called. Failed
  overflow and bounds checks stop the kernel with a trap; `-foverflow=wrap`
  removes the overflow checks.
- Kernels are written against raw pointers.
- Only kernel entry points are visible outside a PTX module. Every other
  function and global is local to it.
- An operation the target cannot perform, such as one that needs a newer GPU
  generation than `-mcpu` names, fails the compile with LLVM's message.
