# Data-oriented comparison with the checked-out Zig source

This comparison is source-backed against the sparse Zig implementation checkout
at commit `4812a98ce` (2026-10-18), not a performance comparison or a claim that
its exact implementation details match the current release. The older source
snapshot at `738d2be9d` described incremental compilation as unfinished. Zig
0.16.0 then documented support for the self-hosted ELF linker and LLVM backend;
Zig 0.17.0 says most projects targeting `x86_64-linux` can use incremental
compilation with `-fincremental --watch`, while noting remaining bugs and planned
expansion. At the `4812a98ce` snapshot, `InternPool.zig` uses typed maps
for distinct dependency classes (including `namespace_deps` and the exact
`namespace_name_deps` key of namespace plus name), then stores edges in a dense
`DepEntry` array with reusable `u32` indices and a free list. Each edge links
both into its dependee's invalidation list and its depender's replacement list.
`AnalUnit` packs a kind tag and a `u32` identity into one `u64`. Zig AIR also
uses `MultiArrayList` for instruction columns plus a separate `extra` payload;
the liveness pass obtains tag and data columns separately. The `InternPool`
mutation arena has compilation lifetime because concurrent readers can retain
old hash-map metadata after growth; it is not merely a short-lived scratch arena.

Elisa already uses graph-local `u32` query and edge IDs, dense node/edge arrays,
edge reuse, pooled key/value bytes, and session/request allocation regions.
Its body facts and resolver name surface are partitioned by record category:
function records, direct facts, grants, per-name counts/flags, and owner/name
pairs live in separate dense arrays. The query node itself remains an
array-of-structs, with its status and adjacency links deliberately placed first
for invalidation walks. These are observed layout choices in source; they do
not establish that any of them improve compile time. Elisa's query IDs are
compact handles within the retained graph; they are not Zig-style tracked IR
identities reconciled from one syntax update to the next. The serialized query
key is what finds a reusable node across requests, so AST pointers or transient
declaration-row IDs still must not escape into retained facts.

Elisa's dependency graph is currently session-local. `IncrementalSemanticSession`
owns query keys, nodes, edges, and canonical values, while the sidecar codec
serializes `IncrementalSemanticSnapshot` facts and omits those graph structures.
A process restart can restore portable fact snapshots but must rebuild the query
graph; report same-process warm reuse separately from process-restart warm
reuse. See [`IncrementalSemanticSession`](<../../../src/semantic/incremental/incremental_function_facts.elisa#L284>) and the [snapshot codec](<../../../src/semantic/incremental/incremental_snapshot_codec.elisa#L1>).

Two Zig ideas should remain hypotheses until profiled. First, a hot-state
structure-of-arrays split for query invalidation could reduce cache traffic
because a node stride is much larger than the status/link fields read on common
walks; compare graph-walk time and bytes/counters on the same retained-edit
workload before changing it. Second, Zig-style typed reverse maps by semantic
name become useful only when a checker query records a complete typed binding
fact and name edits must find its dependers. Current `NameLookup` nodes instead
have empty dependency lists and validate an exact per-name input on each read;
their cached pair does not identify a binding, so adding reverse maps now would
state without skipping semantic work. The live driver now keeps parser-owned
source bytes and ASTs in `@source`, while request scratch and semantic-output
regions hold temporary data and collected snapshots. This follows the parser's
current ownership contract: AST nodes borrow source text, and the parser API is
not generic over an arbitrary child request region. R43's attempted child-region
version failed Stage0 type checking at those parser calls; the live driver has
since restored parser-owned data to `@source`. R45 also reported an inferred
region escape when a disabled lookup context was returned and pushed by value;
the live semantic API now pushes that context in place. R46 failed before
semantic checking on helper effect syntax. Stage0 proof seeds R56, R57, and R58
all ended with status 1 and produced no object. R57 was snapshot-stale for the
current IFC and ownership-lookup edits. R58 was source-matched: its before/after
manifest reports tree SHA
`6312a37f852c15f6582aeb33c96bb63400aa90bb4d00dfefe4a09484590d6ba0`, and the
frozen `.elisa` tree compared byte-for-byte with the live tree. R58's current
blockers include nested request-region escapes in `incremental_function_facts.elisa`
at lines 1543, 3351, 3363, 3370, 3375, and 3381; undischarged selected-row
witness contracts in `ownership_binding_lookup.elisa` at lines 35, 175, and
372; and the two `semantic_api.elisa` lifetime escapes at lines 880 and 998.
Other semantic proof failures were also present in that broad seed. No R58 IR
or assembly was emitted, so it does not qualify the incremental prototype or
any layout change. The later R61 seed also ended with Stage0 status 1 and no
object, IR, or assembly. Its frozen tree differs from the live tree in IFC,
ownership lookup, semantic API, EASM composition, and global-permission analysis,
so its diagnostics apply only to the captured version. R63 later used a patched
StoreFlow Stage0 compiler (SHA-256
`fe96f432eeb205c9ed883b594fb7144cd9aaa9084f6435a83f199f39ba530cd2`) and
exited 1 without an object, IR, or assembly. Its frozen source tree SHA was
`0302f7c33dd7735fb83cd6f7cfefe88beba549ee5bd63f3aa21a71f4d15b8d29`; three
source files changed after capture: `check_fn_value_effect_row.elisa`,
`check_global_permissions.elisa`, and `ownership_binding_lookup.elisa`. R63
reported 25,600 source diagnostics (25,435 warnings and 165 non-warning
entries). The IFC region escapes at lines 1544, 1671, 3352, 3365, and 3378;
`semantic_api.elisa` local diagnostic-text lifetime/output-region errors at
809, 817–834, 880, 900, and 998; and EASM invariant/ensure failures around
446–450 and 547 are from files byte-identical to live sources. The GP immutable
slot error, `check_fn_value_effect_row` API mismatch entries, and ownership
postcondition entries are stale relative to those three changed files. R63 is
not the clean-Core qualification lane, and none of these failed seeds produced
codegen artifacts. R64 also used the patched StoreFlow Stage0 compiler and
exited 1 without an object. Its before/after manifests match at source-tree SHA
`73f5f091311bd3cca1f42940a4194959e902752d113d780136831d64282ad2d1` and stat
fingerprint `3251d314446697a96061425420c6ae3f0217fd63784339d0693716ec388eb81e`.
It reported 25,626 source diagnostics (25,435 warnings; 191 non-warning headers
at 107 unique locations). At completion, live source differed in EASM composition,
function-value effect rows, Global-permission analysis, strict-unsafe checks,
and semantic API. Those five files account for 76 non-warning headers and do
not qualify their latest versions; 115 headers at matching files include ten
IFC region escapes at lines 1544, 1671, 3352, 3365, and 3378, plus 48 ownership
proof headers centered on postconditions at lines 168, 266, and 384 and
invariants at 290, 291, and 333. Subsequent local IFC edits changed
`incremental_function_facts.elisa`, so its R64 diagnostics are now a baseline
for the pre-follow-up file rather than qualification of the current source.
R64 is also
not the clean-Core qualification lane. Neither R63 nor R64 emitted codegen
artifacts, so no LLVM IR or assembly comparison is available for these edits.
R65 used the same patched StoreFlow Stage0 compiler and exited 1 without an
object, IR, or assembly. Its before/after source tree SHA was
`52e755a96102549f053aaf4033e8c60aa0181198b86b420e10be25750ab8ad92`, with stat
fingerprint `66616dddfe325d30d4bb0bc1f8549578bd1e080fad73abf8722a91c0e4e67412`
and recipe SHA `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`.
The log contained 25,438 warnings and 195 non-warning diagnostic lines at 105
unique source locations. Three files changed after capture:
`check_strict_unsafe_ops_views.elisa`, `incremental_function_facts.elisa`, and
`ownership_binding_lookup.elisa`; their 54 strict-unsafe, 10 IFC, and 48
ownership-proof diagnostics are stale for the live tree. Matching files still
reported a mutable-alias error in `semantic_api.elisa:978`, output-region
escapes at `:872` and `:990`, and missing `Global` grants around
`check_global_permissions.elisa:1266` and `:1273`. `check_fn_value_effect_row`
also reported outer-context mutation errors and a mutable-authority mismatch.
R65 did include the diagnostic-text pool patch but predates the latest IFC
request-region and reanchor-plan changes. It used the alternate StoreFlow
bootstrap, not the clean-Core qualification lane.
R66 also used that alternate bootstrap and exited 1 without codegen. Its before
and after source tree SHA was
`57766bd4d6a7c516ac8e690432efdd313fabf35c5fbf280d50abf4b6d51d2ae0`, with stat
fingerprint `be80b101ee0b8739ea42201099a6a1c3af83a1843fba2a4de04d0c43879b6238`.
The IFC file matched the live tree after the run. It reduced the earlier ten IFC
region-lifetime headers to five: source-region escapes through argument 13 at
lines 1544, 3359, and 3372; through staged-plan argument 4 at line 1665; and
through reanchor-snapshot argument 3 at line 3346. The request-metrics output
region change removed the previous output-to-argument-13 findings, but these
source-to-output lifetime paths remain unresolved. Across the seed there were
137 non-warning diagnostic headers at 80 locations; semantic API, GP, and
ownership files changed after capture, so their R66 diagnostics do not qualify
the current versions. No Stage1 object, LLVM IR, or assembly was emitted.
Do not infer an RSS reduction yet. The
current line map is explicitly published into the
lexer's reusable process-owned buffer. The sidecar snapshot and incremental
query graph have separate longer lifetimes and must own or copy any retained
bytes. See
[`elisac_incremental_server.elisa`](<../../../src/driver/elisac_incremental_server.elisa#L66>),
[`ast_nodes.elisa`](<../../../src/parser/ast/ast_nodes.elisa#L4>),
[`name_store.elisa`](<../../../src/parser/core/name_store.elisa#L7>), and
[`lexer_line_map_cache.elisa`](<../../../src/lexer/lexer_line_map_cache.elisa#L18>).

Packing the six boolean facts into a flags byte historically reduced the
`NameLookup` encoding from 22 to 17 logical bytes. Current input schema 4 also
removes total same-name `symbol_count`, which neither classification formula
reads, bringing the payload to 13 bytes. The v4 precision change has not yet
passed a source-matched build or parity validation. Benchmark it against v3
with identical lookup results and diagnostics, recording committed input bytes,
bytes hashed/compared, retained value-pool capacity, allocations, and both
lookup-loop and full-request time. The expected storage delta is small, so keep
it only with a demonstrated memory or timing benefit. This is separate from
bypassing `NameLookup` graph evaluation on a valid surface, which tests query
overhead rather than layout.

An opt-in direct-surface A/B route is available in the serial `Expr.Ident`
resolver. Enable `ELISA_STAGE1_INCREMENTAL_QUERY_GRAPH=1` for the graph control;
add `ELISA_STAGE1_INCREMENTAL_NAME_LOOKUP_DIRECT=1` to bypass only each
NameLookup graph evaluate/commit and compute `(known, module_only)` from the same
valid finalized row. Both arms retain identical lexical-bound checks and surface
construction; an inactive context or invalid surface keeps the cold classifier.
The direct route does not cache a checker result or skip semantic work. The paired
runner's opt-in `--include-direct-surface` mode now has graph-off, graph-on, and
direct-surface arms; its existing call-facts fixture uses a distinct callee per
caller, and its `shared-calls` fixture sends many callers through one callee.
Routing transcripts and body-cache counts are checked before the timing arms.
These synthetic fixtures contain no imports or import annotations, so they do
not qualify import-heavy surface construction. Missing-name, hidden-member, and
ambiguous-name controls also remain future parity work. Require diagnostic/result
parity before generalizing a timing result.

The report currently exposes `name_lookup_hits`,
`name_lookup_direct_surface_classifications`, and
`name_lookup_classification_chain_visits`. For attribution, also capture surface
build attempts/success, elapsed build time and row counts separately from lookup
time; graph evaluate/commit counts, encoded key/input bytes and hash/exact
comparison bytes; lookup count and lexical-bound rows; allocations/capacities;
and whole-request wall time. The existing chain counter omits surface setup,
lexical scans, encoding, and graph work, so it cannot alone establish a win. Keep
the result unmeasured until the paired run reports those costs.

A separate source-backed lifetime cost is the prior snapshot clone on retained
requests. `ifc_clone_session_snapshot` copies the byte pool and each fact array
into request storage, and the caller does this before checking whether the new
source is identical. The exact-source path needs request-local anchors and
returns a request-owned snapshot, so that case still needs an owned result. On
the changed-source path, however, `ifc_collect_function_facts` receives the
prior snapshot as an immutable reference; the reuse helpers read prior rows and
append rebound facts into a distinct current snapshot. A region-aware read-only
view over the session snapshot could therefore avoid copying all old bytes and
records on edits. A first step would compare source bytes and the stored source
path directly in retained storage before cloning; only changed-source requests
with a matching context/path need the borrowed prior view. Exact-source requests
would keep the clone for mutable reanchoring, and context/path mismatches would
keep the cold reset path. This is a hypothesis, not a measured win: the session
and portable snapshot types currently differ, and the collector also receives
the whole session mutably for query-graph operations. The view must remain
immutable and scoped to collection, and the compiler must prove it does not
alias any snapshot mutation before `ifc_session_store`; if it cannot, split the
mutable graph capability from snapshot ownership first. The existing
`incremental-session-prior-clone` timer should quantify clone time against
retained-edit time. A benchmark should compare copied bytes by pool, clone time,
collector scans, session-store copies, total retained-edit time, and exact
diagnostics/body-fact parity. Keep this experiment separate from the smaller
`NameLookup` direct-surface arm above.

For exact-source hits, the reanchor plan has a smaller scratch-allocation
candidate. It stages one `function_matched_previous` boolean per function by
copying `record.cacheable`, then applies that value back to the same record's
`matched_previous` field; the boolean array has no other use. Applying directly
from `snapshot.functions[index].cacheable` would remove that buffer and its
fill/copy passes. The builder also knows the upper bounds for current anchors
and self-assignment ranges from `snapshot.functions.count`; when the
self-assignment stream validates, its fact count bounds the rebinding-anchor
array. Reserve those arrays before filling them, reserving zero self-assignment
anchors when the stream is rejected. This preserves the existing build-then-
apply transaction, but fewer allocations or lower exact-hit time are hypotheses.
Benchmark exact-source hits across small and large fact sets, recording
reanchor time, allocation count, peak scratch capacity, and exact snapshot and
diagnostic parity. These are upper-bound reservations under the existing
1,000,000-record guard; an early reanchor rejection can allocate the full
function/range capacity before the source walk finishes, so include early-failure
cases and peak capacity when deciding whether to keep the reservations.

The opt-in direct-mode arm applies the source-derived formula from recommendation
3, including its exact built-in and region-name forced cases. Keep local-binding
checks ahead of it, and fall back to the cold resolver if the context is inactive
or surface finalization is invalid. First compare the direct arm with the cold
result and diagnostic stream on every listed edge case, then compare its timing
with graph evaluation.

Measure the lookup loop, semantic request, and full retained request separately;
also record surface-build time/allocations and retained node/key/value capacities,
since graph clearing can leave pool capacity allocated. Require exact
`(known, module_only)` and diagnostic parity for missing names, declaration
additions/removals, imports, aliases, duplicate names, module-only names, region
names, built-ins, local shadows, invalid surfaces, and session resets. A graph
hit counter alone cannot show that semantic checking was skipped: this query
only classifies names, while `FunctionBodyFacts` still depends on broad
`SourceInput` and does not bypass the checker.

The backend also exposes an owned configured-target descriptor in
`src/backend/target_machine/codegen_target_machine.elisa`. It captures machine and module
triples, machine and module data layouts, CPU, and feature strings, and reports
unsupported when the module and machine disagree. Native artifact discovery in
`src/driver/elisac_artifact_identity.elisa` can locate the executable and the
image containing `LLVMContextCreate` on Linux and macOS. It intentionally does
not produce mapped-image digests: path hashing alone cannot prove which bytes
the process loaded. The Stage1 CLI's O0 shard cache still has no driver caller.
Elisa Core's separate Go compile-server now calls
`IncrementalObjectSession.WriteObject` for named incremental object requests,
but the saved integration and benchmark evidence is revision-mismatched and
does not establish current-tree end-to-end speedup. These are distinct paths.

The working repository's current status and measured baselines remain in [incremental compilation design](../../compiler/incremental_compilation/README.md). The [partition object cache](../../compiler/partition_object_cache.md) has since replaced the O0 shard cache. This reference study does not qualify the full incremental-compilation objective and did not run the test suite.
