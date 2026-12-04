# Elisa documentation

Start with the [quickstart](../README.md#run-your-first-program) and
[language style guide](../STYLE_GUIDE.md) if you are new to Elisa.

## Language and interop

- [Language notes](language/) cover integer behavior, regions, concurrency, and other language features, including [optional borrows](language/optional-borrows.md), [refinements and contracts](language/refinements-and-contracts.md), [returning a grown container](language/returning-grown-containers.md), [half-precision `f16` values](language/half-precision.md), [where container literals and comprehensions allocate](language/container-literal-regions.md), [filling a fixed-size array with a comprehension](language/fixed-array-comprehensions.md), [the length of a fixed-size array](language/fixed-array-length.md), [starting a value at zero with `zeroed` or `[]`](language/zero-filled-arrays.md), [making a view of an array](language/views-of-arrays.md), [where a module alias can be used](language/module-aliases.md), [where a type's name can be used](language/type-names-in-scope.md), [how many generic arguments a struct takes](language/generic-arguments.md), and [cloning values](language/cloning.md).
- [Automatic memory management](automatic-memory-management.md) explains lifetime and allocation rules.
- [Expression forms](119_expression_unification.md) describes how value-producing blocks and control flow fit together.
- [Calling Elisa from C](interop/c.md), [Python extensions](interop/python.md), [WebAssembly](interop/wasm.md), and GPU kernels for [NVIDIA](interop/nvidia.md), [AMD](interop/amd.md) and [Apple](interop/apple.md) have runnable examples.

## Working on the compiler

- [Contributor guide](development/) covers verification, runtime synchronization, and generated files.
- [Compiler internals](compiler/) covers the self-hosted implementation and incremental compilation.
- [Qualification](qualification/) contains diagnostic and proof qualification material.
- [Roadmap](development/roadmap.md) records planned work and measurements.
- [Historical notes](history/) and [measurements](measurements/) record past experiments. The [porting gaps](PORTING_GAPS.md), [backend port notes](backend_port_notes.md), and [Stage1 performance notes](stage1_performance.md) also describe specific historical revisions.
