# Compiler incrementality reference study

**Research snapshot:** 2026-10-18; official Zig 0.16.0 and 0.17.0 status checks: 2026-10-19
**Purpose:** extract concrete incremental-compilation and data-layout ideas for Elisa from Zig, rustc, Clang/LLVM, and GCC. Most source checkouts and generated comparison artifacts are under the ignored `build/research/compiler-sources/` directory. Newer Zig and Clang source checks are under `/private/tmp/elisa-compiler-research/`.

## Parts

The rest of this document is split into these parts, in their original order:

- [Reference compilers, generated code, and recommendations](reference_compilers.md): How Zig, rustc, Clang/LLVM, GCC and Elisa Core approach incremental compilation, an equivalent generated-code comparison, and the resulting recommendations for Elisa.
- [Elisa prototype from this study](elisa_prototype.md): The private query graph prototype built in Elisa's semantic session during this study, and what it does and does not yet establish.
- [Data-oriented comparison with the checked-out Zig source](zig_data_oriented_comparison.md): A source-backed comparison of the prototype's data layout with the checked-out Zig compiler source.
- [Follow-up findings and later notes](follow_up_findings.md): Follow-up findings from 2026-10-18, the manifest of studied source checkouts, a per-name fact table rollout sketch, and the Core owner census on budget exhaustion.
