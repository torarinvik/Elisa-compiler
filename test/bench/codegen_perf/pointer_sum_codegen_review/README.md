# Pointer sum codegen review

This comparison compiles the same `sum64(values, count)` pointer kernel for Elisa,
Clang C, Rust, and Zig. It is a small optimizer/codegen probe, not a language-wide
benchmark and not the `darray_counted_fill` workload.

## Parts

The rest of this document is split into these parts, in their original order:

- [Generated loop, timing, and Stage1 build status](loop_timing_and_build_status.md): The generated `sum64` loop, exploratory timings, and the current Stage1 build status.
- [Current counted-fill source audit](counted_fill_source_audit.md): Alias metadata safety, fixture semantics with a Clang control, frozen-source gates, early Stage1 seed attempts, the Stage0 loop comparison, and LLVM and Clang interleave probes.
- [Counted-fill source audit: 2026-10-19 attempts and probes](counted_fill_attempts_2026_10_19.md): The 2026-10-19 series of Stage1 seed and bootstrap attempts, semantic gate rechecks, the counted-fill Clang interleave control, and the LLVM C API hoisting probe.
