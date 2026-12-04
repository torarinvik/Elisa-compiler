# Incremental compilation design

## Active implementation objective (2026-10-17)

Develop fast incremental compilation across ordinary edits, rather than waiting
for the outstanding compiler proof diagnostics to reach zero. All development
and measurements now run locally. The existing whole-object cache and narrow
Global-authority experiment below are foundations, not completion of this goal.

For low-level profile and generated-code caveats, see the
[incremental bottleneck review](../../history/incremental_bottleneck_review.md).
For the Zig, rustc, Clang/LLVM, and GCC design comparison, see the
[compiler incrementality reference study](../../history/compiler_incrementality_reference_study/README.md).

A local profiled bootstrap at core `a5f8100b` and stage1 `c2e8b8551e94`
took 111.82 seconds wall time, 107.74 seconds user time, 32.17 seconds system
time, and 5,091,180,544 bytes peak RSS. It stopped at semantic diagnostics;
it establishes no optimization, emission, or linking baseline. The Go CPU profile
sampled substantial allocation/clearing cost (`runtime.memclrNoHeapPointers`
46.76%, `runtime.madvise` 14.84%). Child solver CPU is outside that profile.
These are one-run observations, not a speedup claim. Raw local evidence is in
`build/verification/incremental-baseline/` (ignored build artifacts).

The implementation must make unchanged function analysis reusable. Start with
tracked semantic queries and a versioned function-result representation; avoid
persisting mutable AST, SymbolTable, or LLVM handles. Separate body identity from
the callable interface, including contracts, inferred effects and borrows,
constant evaluation, ghost definitions, generic specialization and inlining
dependencies. Track lookup-set dependencies as well as selected callees: adding
an overload or implementation can change an unchanged caller's resolution.

Retained results must rebind diagnostics to current source anchors, replay
errors as well as successful results, and invalidate on changes to options,
compiler semantics, dependencies, target, or runtime inputs. Corruption and
unsupported cases must take the clean path. Reuse must not require an entirely
error-free translation unit. Persistent exact-query SMT reuse can be a supporting
layer, but is not a replacement for semantic dependency tracking.

Qualify cold, unchanged, independent body edit, callee body edit, signature or
contract edit, constant edit, added/removed overload or implementation, include
edit, source relocation, and corrupt-cache cases. Compare clean and incremental
diagnostics, inferred results, native behavior and output policy. Report visited
and reused functions plus phase time; measure with whole-object avoidance
disabled when testing partial reuse. Keep backend artifact reuse as a subsequent
boundary with explicit optimizer dependencies and cold/warm parity.

## Parts

The rest of this document is split into these parts, in their original order:

- [Query graph foundations and pipeline baselines (2026-10-18)](graph_foundations_and_baselines.md): Zig-inspired query graph and artifact-identity foundations, the bootstrap query publication measurement, and the native edit-pipeline baseline.
- [Historical local implementation snapshot (2026-10-11)](historical_snapshot_2026_10_11.md): The opt-in persistent cache for one narrow Global-authority case as it stood on 2026-10-11, with its measurements.
- [Design and implementation stages](design_and_stages.md): The original design: goal, current seams and limits, the first semantic artifact (function body fact records), invalidation and fail-closed rules, the code generation stage, and staged acceptance criteria.
- [Current production integration boundary](production_integration_boundary.md): How the driver hands exact source to the semantic session, and the first half of the typed semantic query graph status: name lookups, body-fact dependencies and projections.
- [Typed semantic query graph status, continued](query_graph_qualification.md): The second half of the query graph status: the retained-session harness, graph capacity limits and data layout, 2026-10-19 seed results, remaining cold-path precision gaps, and the driver source context boundary.
- [Native partition reuse and session hosts (2026-10-18 to 2026-10-27)](partition_reuse_and_session_hosts.md): Native partition reuse, a fresh-process submit cache check, the self-host bottleneck review, the Stage1 semantic-session and compile-session hosts, and fresh-process disk-cache measurements.
- [Partition cache and code generation measurements (2026-10-27 to 2026-10-28)](partition_cache_measurements.md): Chunked dispatcher code generation, the persistent partition cache on body edits, parallel-for workers, the macOS GC target, object hits on contract edits, lexer token reservation, skipped LLVM verification on exact hits, and disk-sidecar parity.
