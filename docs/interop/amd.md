# Elisa on AMD GPUs

Elisa compiles GPU kernels to an AMD GPU code object, the file HIP's module
loader takes at run time. Compiling needs `ld.lld`, LLVM's linker; ROCm is
needed only to run. Compile the
[scale-and-add example](../../examples/gpu_scale_add.elisa) from the
repository root:

```sh
mkdir -p build
scripts/elisac_stage1.sh -O2 -mcpu=gfx1200 -emit hsaco -o build/scale_add.hsaco examples/gpu_scale_add.elisa
```

`-emit hsaco` selects the `amdgcn-amd-amdhsa` target by itself. `-mcpu` names
the GPU the code object is for, such as `gfx1200` for the Radeon RX 9000
series or `gfx942` for the Instinct MI300; `rocminfo` lists the installed
GPU's name. A code object runs only on the GPU it names.

The compiler writes the target's object file and links it into the code
object with the installed LLVM's `ld.lld`, or the one on the `PATH`. Set
`ELISA_LD_LLD` to the linker's path when it is somewhere else; ROCm ships one
at `/opt/rocm/llvm/bin/ld.lld`.

## Writing a kernel

The same source compiles for NVIDIA and AMD GPUs. Include the standard
library's GPU module, mark the function with `@callconv(gpu_kernel)` and
export it under the name the host program will look up:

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
`void`. `@callconv(amdgpu_kernel)` marks a kernel for AMD GPUs only. On any
target that is not a GPU the markers do nothing, and the module's functions
describe a launch of a single thread.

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

The GPU module offers the same functions on both kinds of GPU:

| Need | Functions |
| --- | --- |
| Where this thread is | `Gpu::thread_in_block`, `Gpu::threads_per_block`, `Gpu::block_in_grid`, `Gpu::blocks_in_grid`, `Gpu::thread_in_grid`, `Gpu::threads_in_grid` |
| Waiting for other threads | `Gpu::block_barrier`, `Gpu::grid_barrier` |
| Single-precision math | `Gpu::square_root`, `Gpu::absolute`, `Gpu::exponential`, `Gpu::natural_logarithm`, `Gpu::sine`, `Gpu::cosine`, `Gpu::hyperbolic_tangent`, `Gpu::logistic` |

The positions describe a launch laid out along one dimension. A block's
threads run in groups of 32 or 64, depending on the GPU; nothing in the
module depends on which.

`Gpu::block_barrier` also makes each thread's writes visible to the rest of
its block. `Gpu::grid_barrier` holds every thread of the launch, so every
block must be running at once. Launch such a kernel with
`hipModuleLaunchCooperativeKernel`, which refuses a grid too large for that,
and pass a zeroed `AtomicCell[i64]` on the device for the barrier to count
arrivals in.

Anything the module does not wrap is an LLVM intrinsic, declared like any
other, as long as it takes and returns only numbers:

```elisa
@intrinsic("llvm.amdgcn.workitem.id.y")
extern thread_row_in_block() -> i32
```

## Memory shared by a block

A `global mutable` of type `BlockShared[T]` lives in the memory each block
of a launch has for its own threads:

```elisa
global mutable partial_sums: BlockShared[array[f32, 256]]
```

The memory starts with no defined contents and lasts until the block ends.
Its size counts toward the block's limit.

The array's length can be a constant rather than a literal, such as
`array[f32, VALUES]` with `const VALUES: u32 = 256` declared beside it.

## Half precision

A kernel may read and write buffers of `f16`, a 16-bit float
([half precision](../language/numbers_and_platforms/half-precision.md)). `.f16()` becomes one
instruction that rounds to the nearest `f16`, ties to even:
`v_cvt_f16_f32`, or, where the value is a product, a mixed multiply such as
`v_fma_mixlo_f16` that rounds the product to an `f16` in the same step. A
store of an `f16` writes 16 bits. A struct parameter with `f16` fields is
laid out as a C struct with `_Float16` fields.

## Arrays a thread holds

As on [NVIDIA GPUs](nvidia.md#arrays-a-thread-holds), a counted loop with
constant bounds that runs at most 32 times and indexes a fixed-size array
with its counter is unrolled in full. Every index into the array is then a
constant, so the array stays in the thread's registers instead of its much
slower scratch memory.

## Loading a kernel

Load the code object with `hipModuleLoad` or `hipModuleLoadData`, find the
kernel with `hipModuleGetFunction`, and start it with
`hipModuleLaunchKernel`. Scalars and pointers are passed as in C. A `view[T]`
parameter is two parameters, a pointer to its first element and the number
of elements as a 64-bit unsigned integer, as for an [exported C
function](c.md). A struct parameter is passed by value: the host passes a C
struct with the same fields in the same order.

## Sharing memory between threads

The standard library's atomic cells work in a kernel, as on NVIDIA GPUs. On
a GPU they order against the other threads of the same device, not against
the host or other devices.

## Limits

- A kernel must not reach the Elisa runtime. Allocation, `region` blocks,
  panics with messages and console output have no GPU implementation, so
  the compiler refuses the kernel and names the functions it called. Failed
  overflow and bounds checks stop the kernel with a trap; `-foverflow=wrap`
  removes the overflow checks.
- Kernels are written against raw pointers.
- Only kernel entry points are visible outside a code object.
- An operation the target cannot perform fails the compile with LLVM's
  message.
