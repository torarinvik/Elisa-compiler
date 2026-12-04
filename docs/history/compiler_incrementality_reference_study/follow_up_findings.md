# Follow-up findings and later notes

## Follow-up findings (2026-10-18)

Elisa Core's native object cache assigns incremental shards by a stable hash of
each function name in incremental_clone.cpp in Elisa-core (`compiler/src/backend/incremental_clone.cpp`);
the instruction-weight prefix partitioner in
parallel_emit.c in Elisa-core (`compiler/src/backend/parallel_emit.c`)
is used by ordinary one-shot emission. Therefore a body edit does not move unchanged functions
between incremental shards. A request-local clone-plan prototype was measured
with three alternating before/after pairs. It preserved the expected cache
behavior (8 reused / 0 emitted for unchanged input; 7 reused / 1 emitted after a
body edit). The unchanged median rose from 117.08 ms to 140.61 ms, with noisy
three-pair timing. The previously reported body-edit medians (157.85 ms to
136.75 ms) are withdrawn as performance evidence: the edit fixture grew
`work0` by 16 terms per timed iteration, and separately calibrated runs could
therefore average different module sizes. The raw values remain in the archive
only. Plan preparation itself was about 0.2 ms. The runtime prototype was
discarded; a fixed-size, same-length body-edit rerun is still needed before
comparing edit timings. The
raw summary in Elisa-core (`build/verification/incremental-native-clone-plan-20261018/summary.json`)
and archived harness remain available. This does not establish a native-cache
speedup from hoisting the repeated clone preflight.

The persistent semantic server has an unmeasured request-memory boundary in
[`elisac_incremental_server.elisa`](<../../../src/driver/elisac_incremental_server.elisa#L73>).
It opens `request_scratch` around source processing, but parser and AST types
still use global `@source`, so token/AST reclamation by request has not been
established. The exact-source R49 seed (`eeaa71e3`) failed on request-source or
request-scratch values flowing through the longer-lived session argument at
`elisac.elisa:450,468,518` and `elisac_incremental_server.elisa:161,164`. One
source-level lead is that `ifc_session_store` reads and copies source, identity,
and options bytes into session-owned arrays, but its input borrows do not
declare explicit regions; the collector then forwards those borrows alongside
the session. Explicit borrow-region parameters may help the checker see this
copy-only boundary, but only a matching seed can verify that. After a passing
lifetime check, a repeated-edit memory control should measure retained
high-water capacity.

The Core parser's
`functionBodyNeedsAutoRegion` in Elisa-core (`compiler/src/parser/parser_statements_parseforheaderexpr_to_parsebracematchstructpatternarg.go:525`)
has a parent/current synthetic A/B using five 100 ms samples per case. For nested
`ExprBlock`s at depth 12, median time fell from 3.31 ms to 36.2 us, with
allocations from 294,912 B / 12,288 allocs to 1,456 B / 44. Mixed nested blocks
at depth 12 fell from 665 ms to 130 us, with approximate allocations from 51.0
MB / 2,125,765 allocs to 2,320 B / 80. Statement-only depths 16/32/64 instead
became about 2.0x / 1.9x / 1.9x slower, with identical allocation counts and
bytes. The result supports the `ExprBlock` memoization for those synthetic
shapes and exposes a separate statement-only cost; it does not establish a
whole-parser speedup. The current source still repeats full reflective scans
for auto allocations and constructed-struct forwarding on recursive statement
lists, before consulting its `ExprBlock` memo. A postorder list summary or
predicate visit counters are the next useful steps, preserving `RegionStmt` and
`InStoreStmt` boundaries.

These measurements used parent parser source at
`39c7f806f58f2b5a3ba2abd46b59c5b74312f1be` (SHA-256
`b22967b5fd2e102038f91982677b9b2521e507ed77fc01eff6d0d3ddd1c66e67`), current
dirty parser SHA-256
`551ab16b9bb63030eccd7fcb2074bebf88b15c3e272ff3c826512a93ff77f3b9`, and
fixture SHA-256
`0d577dd441fdfd50a2064d9794886eb82efaacf2b84468c1eb5d6961f1138ea9`. The
benchmark command was `go test -run='^$' -bench='^BenchmarkAutoRegion'
-benchmem -benchtime=100ms -count=5 ./src/parser`. Its transcript was
reconstructed from captured command output without a rerun; the approximate
parent allocation figures remain explicitly approximate. See the
`auto_region_parser_ab_20261018.log` transcript, SHA-256
`7480ec5d7af186153aac12b8ee9e5037893784851edcebf6510bd0dd12bb5be9`.

The Core parameter-store visitor at
analyzer_param_store_targets.go in Elisa-core (`compiler/src/semantic/analyzer_param_store_targets.go`)
also needs binding-scoped source and target backing-store provenance; its current
same-spelling shadow fixture can pass without proving renamed-local provenance.
Add renamed-source, global-backed-local-container, and simple-rebind controls
before trusting those summaries.

Gate L's Stage1 seed used the current-Core bootstrap binary but failed before
producing an object. Its complete path/message diagnostic multiset matches Gate
H exactly (25,541 diagnostics: 25,400 warnings and 141 nonwarnings); Gates I and
K each had 25,540, with one fewer `scan_instruction` postcondition failure.
The `easm_compose_span` proof failures remained in L. After the L log completed
at 17:50:25, the live `easm_compose_text.elisa` changed at 17:50:49 from local
`ComposeSpan` temporaries to inline struct literals, so Gate L does not qualify
that newer edit. A fresh gate must use the current frozen source and should
compare full diagnostic multisets, not only the touched function's error count.

Gate N isolated a nullable disabled session in
`incremental_function_facts.elisa` but also failed before producing Stage1. Its
normalized diagnostics improve over K by exactly one nonwarning: the inferred
region store into the disabled session's `output` container disappears. The
arg-14 inferred-region store and aggregate-return-local-reference diagnostics
remain. This is a partial diagnostic improvement, not a lifetime fix or source
qualification. A separate review correction confirmed `anchor.name` is consumed
when replaying self-assignment diagnostics; the collector's `source` input and
returned snapshot are both `@output`. Therefore an unannotated helper parameter
alone does not prove a dangling reference. Any next lifetime change should
establish whether the snapshot can outlive `source` at its callers or give the
anchor owned spelling storage. Gate N log SHA-256:
`f8d407ee99da4ed87958018de9d6d289b0ac3e9084bf1e7732c10d60aad17c30`.

## Source checkout manifest

The implementation-study checkouts are shallow and sparse to keep the local
source study bounded; those revisions were read on 2026-10-18. The newer Zig
and Clang source checks and official Zig 0.16.0/0.17.0 release status were
checked on 2026-10-19.

| Project | Checkout | Revision |
| --- | --- | --- |
| Zig | `zig`, `src/` and `test/standalone/` | `4812a98ce535e5c3f27c081b94153612cd4817ac` |
| Zig older status snapshot | `/private/tmp/elisa-compiler-research/zig` | `738d2be9d6b6ef3ff3559130c05159ef53336224` |
| Zig LLVM incremental status | [Official 2026 devlog](https://ziglang.org/devlog/2026/#incremental-compilation-with-llvm) | 2026-04-08 |
| Zig release status | [Official 0.16.0 release notes](https://ziglang.org/download/0.16.0/release-notes.html) | 0.16.0 |
| Zig current release status | [Official 0.17.0 release notes](https://ziglang.org/download/0.17.0/release-notes.html) | 0.17.0, checked 2026-10-19 |
| Rust | `rust`, selected compiler crates | `33295d734447c7a2c22c44190f11bce6164a035a` |
| LLVM/Clang | `llvm-project`, Clang/LLVM/LTO/LLD paths | `70a4494e073f57eebb77931a5a2e59f6b5e9e13a` |
| Clang current source check | `/private/tmp/elisa-compiler-research/llvm-project` | `fe04b9b583adcf40c44c3f525682ec28af4509ae` |
| GCC | `gcc`, `gcc/` | `9a00f0797c90485cd70ac86a8751c9565c3979dd` |

## Per-name fact table rollout sketch

A follow-up semantic review proposes indexing exact session-owned spellings as
`(ResolverEnvId:u32, NameId:u32)`, with a compact row of symbol/nonmodule/member
counts plus visibility flags. Keep exact spelling bytes behind `NameId`; do not
use hash-only identity. Keep overload candidates in a separate ordered flat pool
with start/count ranges, because global name classification and overload
selection are different facts. Populate rows alongside existing symbol,
member, alias, region-name, and import registration, then remove the separate
whole-surface finalization pass. Preserve duplicate-member multiplicity and exact
`(owner,name)` visibility; import and alias changes need reverse indexes for
bounded fanout. Missing names need stable empty facts so a later declaration
invalidates that exact key.

For graph reuse, the existing NameLookup helper must expose its query handle and
record per-function read edges; its current dependency list is empty. Evaluate
fact providers before dependers and publish staged rows only with the accepted
snapshot. The main blocker is stable declaration identity: current snapshots
carry whole-surface bytes rather than declaration-level contributions. Until a
safe row-level declaration diff exists, rebuild or fall back on declaration
surface changes. Measure row/candidate bytes, producer probes, finalization time
removed, changed-name count, reverse-closure work, and warm body-only and
unrelated-declaration request time. The current one-pass surface build may still
win for small translation units, so keep this as a measured rollout hypothesis.

A narrower first semantic consumer is a per-function direct `Global.Read` result
for a deliberately small, call-free body grammar such as `return IDENT`. The
existing `gp_axis_facts` path already separates direct body effects from the
later `gp_close_axis` call-graph closure, so the first query can cache only the
direct-read bit and leave calls, writes, overloads, ambiguity, and transitive
closure cold. Its key/input should own the exact function body, namespace path,
and ordered parameter names. Each free identifier must first evaluate a typed
positive-or-negative global-name fact under current module/import visibility;
the function result then depends on those fact handles. This handles an added
global invalidating a previous miss. The current `ifc_walk_expr` manifest is
not complete enough to supply those dependencies: it emits only selected
positive mutable-global facts and rejects readonly, unresolved, or ambiguous
names. Use the existing GP walk as the parity oracle for the supported subset,
and fall back cold for unsupported bodies. This is a source-derived prototype
shape, not a measured win. Exact module/name bytes are sufficient inside the
session graph today; introduce numeric `ModuleId` or `NameId` only with
session-scoped ownership and collision-safe spelling checks.

The live insertion point is the Read branch of `gp_axis_facts`, after any
existing direct-fact projection and before its cold `gp_body_reads` call
([axis walk](<../../../src/semantic/effects/global_authority/check_global_permissions.elisa#L1147>)). Limit the first query to `want_write == false`; a supported `return IDENT` body has no call edges, but the separate Write axis must still run. Give the leaves and function result distinct query kinds. Resolve each exact `(full module path, name)` leaf through the current `GlobalAuthority`/`ga_resolve` path, then commit its positive-or-negative presence result before evaluating the function query. Never persist `module_scope`, a global-row index, or another table-local ordinal. Thread the optional semantic session into `check_global_permissions`; semantic API already carries it, but its current GP call does not pass it. Do not start a second query generation from GP: resolver setup has already begun the request. The narrow query may save one tiny body walk, while recomputing `ga_resolve` still scans current declarations and imports; count leaf work and skipped GP scans and benchmark end-to-end semantic time before claiming a gain.

## Core owner census on budget exhaustion

The Core owner preflight returns `complete=false` with a candidate prefix when
its work-byte budget is exhausted
(`incremental_owner_candidates.go` in Elisa-core (`compiler/src/semantic/incremental_owner_candidates.go:395`)).
`Analyze` admits only known retained candidates in that partial mode, but its
later retirement loop removes every prior owner missing from the partial
`current` set
(`incremental_analysis_session.go` in Elisa-core (`compiler/src/semantic/incremental_analysis_session.go:549`)).
The unseen suffix has unknown liveness. The Core owner's current working patch
preserves every prior key before retirement when `partialCandidates` is true;
this admits no new suffix owners, and a later complete census can retire keys
that are truly absent. Exact source validation still gates product reuse. This
change has not yet been qualified with a targeted partial-census regression or
build measurement. Add a case with a retained function beyond the budgeted
prefix, then edit it and check warm reuse against cold diagnostics; also track
stale-entry retention until a later complete census.
