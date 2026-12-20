# Elisa documentation

Start with the [quickstart](../README.md#run-your-first-program) and
[language style guide](../STYLE_GUIDE.md) if you are new to Elisa.

## Language and interop

- [Language notes](language/) cover integer behavior, regions, concurrency, and other language features, including [regions](language/memory_and_ownership/regions.md), [optional borrows](language/memory_and_ownership/optional-borrows.md), [refinements and contracts](language/types_and_control_flow/refinements-and-contracts.md), [returning a grown container](language/memory_and_ownership/returning-grown-containers.md), [half-precision `f16` values](language/numbers_and_platforms/half-precision.md), [where container literals and comprehensions allocate](language/memory_and_ownership/container-literal-regions.md), [filling a fixed-size array with a comprehension](language/memory_and_ownership/fixed-array-comprehensions.md), [making a view of an array](language/memory_and_ownership/views-of-arrays.md), [where a module alias can be used](language/types_and_control_flow/module-aliases.md), [how many generic arguments a struct takes](language/types_and_control_flow/generic-arguments.md), [cloning values](language/memory_and_ownership/cloning.md), [the length of a fixed-size array](language/types_and_control_flow/fixed-array-length.md), [the sequence protocols `Iterable[T]` and `Seq[T]`](language/types_and_control_flow/sequence-protocols.md), [fold comprehensions](language/types_and_control_flow/fold-comprehensions.md), [const enums and the values of their members](language/types_and_control_flow/const-enums.md), [starting a value at zero with `zeroed` or `[]`](language/memory_and_ownership/zero-filled-arrays.md), [where a type's name can be used](language/types_and_control_flow/type-names-in-scope.md), [which declaration a name means when imports are involved](language/types_and_control_flow/imports.md), [shadowing an outer name](language/types_and_control_flow/shadowing.md), [functions that share a name](language/types_and_control_flow/function-overloads.md), [platform branches with `static if`](language/numbers_and_platforms/target-predicates.md), [measuring elapsed time with `monotonic_microseconds`](language/numbers_and_platforms/monotonic-clock.md), [calling a shared library chosen at run time](language/numbers_and_platforms/shared-libraries.md), [reading the entries of a directory](language/numbers_and_platforms/directories.md) and [including the standard library with `std:` or `@std/`](language/types_and_control_flow/standard-library-includes.md).
- [Automatic memory management](automatic-memory-management.md) explains lifetime and allocation rules.
- [Expression forms](119_expression_unification.md) describes how value-producing blocks and control flow fit together.
- [Calling Elisa from C](interop/c.md), [Python extensions](interop/python.md), [WebAssembly](interop/wasm.md), and GPU kernels for [NVIDIA](interop/nvidia.md), [AMD](interop/amd.md) and [Apple](interop/apple.md) have runnable examples.

## Working on the compiler

- [Contributor guide](development/) covers verification, runtime synchronization, where the helper scripts live, and generated files.
- [Compiler internals](compiler/) covers the self-hosted implementation and incremental compilation.
- [Qualification](qualification/) contains diagnostic and proof qualification material.
- [Roadmap](development/roadmap/README.md) records planned work and measurements.
- [Historical notes](history/) and [measurements](measurements/) record past experiments. The [porting gaps](PORTING_GAPS.md), [backend port notes](backend_port_notes.md), and [Stage1 performance notes](stage1_performance.md) also describe specific historical revisions.
