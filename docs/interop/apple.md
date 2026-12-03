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
structs and constants a kernel reaches are written. A function inside a
module is written as `Module__name`.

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

## Half precision

An `f16` ([half precision](../language/half-precision.md)) is Metal's
`half`, a buffer of them is a `device half *`, and `.f16()` is a conversion
to `half`, which rounds to the nearest one, ties to even. A float literal
takes the type of the float it meets, as everywhere in Elisa: beside an
`f16`, assigned to one, passed for one or returned as one, it is written as
the exact `half` it rounds to, such as `0.0999755859375h` for `0.1`.
Anywhere else it is a `float`. In a program that uses `f16`, a float
literal whose type the writer cannot tell from the declarations it reads is
refused, since it might be either:

```elisa
limit = 0.5    # refused beside f16 values: give it a type, `limit: f16 = 0.5`
```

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
- `Gpu::grid_barrier` and the standard library's atomic cells are not
  written yet and are refused.
- A kernel must not reach the Elisa runtime: allocation, `region` blocks,
  panics and console output have no GPU implementation. Overflow and bounds
  are not checked in Metal source.
- An extern or intrinsic outside the GPU module is refused by name.
- A refused program leaves the output file empty.
