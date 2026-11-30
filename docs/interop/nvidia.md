# Elisa on NVIDIA GPUs

Elisa compiles GPU kernels to PTX, the text form of GPU code that the CUDA
driver loads at run time. No CUDA toolkit is needed to compile; an NVIDIA
driver is needed to run. Compile the
[scale-and-add example](../../examples/nvidia_scale_add.elisa) from the
repository root:

```sh
mkdir -p build
scripts/elisac_stage1.sh -O2 -mcpu=sm_80 -emit ptx -o build/scale_add.ptx examples/nvidia_scale_add.elisa
```

`-emit ptx` selects the `nvptx64-nvidia-cuda` target by itself. `-mcpu` names
the oldest GPU generation the kernel must run on, such as `sm_80` for the
A100; without it LLVM picks its own default.

## Writing a kernel

Mark the function with `@callconv(ptx_kernel)` and export it under the name
the host program will look up:

```elisa
@callconv(ptx_kernel)
def scale_add_element(values: mutable f32&, addend: f32&, scale: f32, count: u32) -> void:
    index: u32 = (block_in_grid() * threads_per_block() + thread_in_block()).u32()
    if index < count:
        values[index] <- values[index] * scale + addend[index]

export fn scale_add(values: mutable f32&, addend: f32&, scale: f32, count: u32) -> void = scale_add_element
```

Only the exported entry point becomes a kernel. The marked function itself
stays an ordinary function, so other GPU code can call it. A kernel returns
`void`. On any other target the marker does nothing.

## Reaching GPU features

Thread positions, barriers and other GPU operations are LLVM intrinsics,
declared like any other intrinsic:

```elisa
@intrinsic("llvm.nvvm.read.ptx.sreg.tid.x")
extern thread_in_block() -> i32
@intrinsic("llvm.nvvm.barrier.cta.sync.aligned.all")
extern block_barrier(identifier: i32) -> void
```

`tid`, `ntid`, `ctaid` and `nctaid` give the thread's index in its block, the
block size, the block's index in the grid and the grid size, each with `.x`,
`.y` and `.z` forms.

## Loading a kernel

Pass the PTX text to `cuModuleLoadData`, find the kernel with
`cuModuleGetFunction`, and start it with `cuLaunchKernel`. Scalars and
pointers are passed as in C. A struct parameter is passed by value: the host
passes a C struct with the same fields in the same order.

## Sharing memory between threads

The standard library's atomic cells work in a kernel. Include them with the
`std:` prefix, which names this installation's standard library from any
project:

```elisa
include "std:elisacore_runtime_atomics.elisa"

def announce(arrivals: mutable AtomicCell[i64]&) -> void can[Atomics.Rmw]:
    _ = atomic_fetch_add_acqrel(arrivals, 1)
```

On a GPU these order against the other threads of the same device, not
against the host or other devices.

## Limits

- A kernel must not reach the Elisa runtime. Allocation, `region` blocks,
  panics with messages and console output have no GPU implementation, so
  the compiler refuses the kernel and names the functions it called. Failed
  overflow and bounds checks stop the kernel with a trap; `-foverflow=wrap`
  removes the overflow checks.
- Kernels are written against raw pointers. Shared block memory and math
  library calls are not wrapped yet.
