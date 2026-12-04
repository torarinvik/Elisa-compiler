# Typed semantic query graph status, continued

The paired retained-session harness now has `zero-fact` and `call-facts` workloads.
Its `zero-fact` fixture is the literal-return `complete_empty_body` control; it does
not cover the broader scanner-proven zero-fact class described above. A future
control should use a multi-statement literal-only body, change an unrelated
declaration, and then mutate the body to read a local/parameter identifier to
prove that the zero-fact cache path is dropped. The `call-facts` workload uses a
distinct leaf callee per body and requires warm `NameLookup` hit
totals to exceed the prime request's same-request duplicate baseline, exposing
aggregate prior-request reuse. It also asserts `direct_fact_count` is one per
`bench_*` body, while the `zero-fact` workload asserts there are no direct facts.
Both workloads compare complete non-telemetry transcripts and body-edit fact
restores. Both graph modes report NameLookup `classification_chain_visits`. That
counter covers only symbol/member rows visited by the fused NameLookup cold
classifier. Direct `name_known` callers such as `Expr.RegionNew`, value-block
captures, and flow checks, plus qualified `Expr.Scope` probes through
`name_is_module`, `ancestor_names_module`, `two_part_names_module`, and
`module_declares_member`, are excluded; this is not total resolver name-chain work.
Lexical bound-name checks still run before the query;
region membership comes from the finalized surface on active queries and is scanned
only on the cold fallback. Surface construction is lazy at the first eligible unbound
read; a request with no such read skips the prepass, while one eligible read still pays it. The benchmark fixture has no locals, region names, or
qualified paths and does not measure those costs.
For `call-facts`, the runner requires positive cold visits on the graph-on prime request,
then fewer visits than graph-off on exact-repeat and body-edit requests. The prime request
seeds the graph and is reported separately from warm body-edit timing ratios. Chain-visit
reductions can include both duplicate same-request reads and retained hits; the counters do
not partition those sources. Timed arms set `ELISA_STAGE1_INCREMENTAL_CACHE_REPORT=1`,
which adds per-row chain-counter work; graph-off visits more rows, so current ratios
include asymmetric telemetry overhead and may overstate graph-on gains. Treat these
timings as instrumentation-biased, not production-equivalent, until a counter-disabled
timing arm exists. The harness records request timers but does not capture compiler
process instructions or cycles. It has not produced a source-qualified performance
result, so its assertions and timing ratios are qualification machinery, not evidence
of a speedup.

Graph admission caps owned key bytes at 8 MiB, canonical input/result bytes at 16
MiB, query nodes and their possible hash-index entries at 65,536, edge slots and
free-list entries at 262,144 each, and one dependency set at 4,096 IDs. The
`SourceInput` key is preflighted from identity/path lengths and rejected before copying
or hashing when it exceeds 8 MiB; the generic key API also rejects oversized keys
before hashing. These rejections preserve the collector's typed-fact fallback. A
conservative logical-storage estimate also caps retained graph data at 32 MiB, including estimated
node/index, edge, free-list, and worklist overhead. Commit checks replacement's
temporary free-list peak before changing graph contents. The estimate uses logical
counts for graph pools and retained capacity for the reusable worklist. `darray` and
dictionary allocators can round other capacities above those counts. In the long-lived
session region, non-tail `darray` growth can also leave old backing buffers allocated
until region teardown, so the 32 MiB value does not bound total retained region bytes
across growth generations. This is an admission bound on estimated payload, not a hard
process-RSS limit. Before qualifying or expanding the current collector caller,
measure/account the graph region's retained bytes or use fixed-size chunks with a
hard capacity.
Each query node carries a u64 invalidation-generation stamp, and the session reuses
a worklist whose retained capacity is included at 8 estimated bytes per slot. The
worklist grows with the reached reverse closure and is reused by later edits; only
generation wrap clears all node stamps. This avoids per-edit O(V) visited-array
initialization and full worklist reservation.
Each node also tracks its incoming-edge count and adjacency validation generation.
Dependency preflight fully checks a chain when its validation generation is stale;
checked local edge splices advance the count and generation together, so the shared
`SourceInput` chain is not rescanned for every body commit. Reverse-closure invalidation
still walks each reached chain and requires the traversed edge count to match before it
changes query statuses, catching a cleanly truncated tail without a per-body O(N²) scan.

The dense query-node record keeps status, adjacency handles, and its invalidation
stamp ahead of the key spans and fingerprints. Its six key/input/result span fields
are checked `u32` values under the 8/16 MiB pool caps. With the current incoming-chain
validation fields, the sequence is estimated at 112 bytes under conventional 64-bit
alignment, versus 136 bytes with `usize` spans; admission budgets 128 bytes per node
to include index overhead. The edge record is 28 bytes by field width and about
32 bytes with conventional alignment; admission budgets 48 bytes. These are
source-level estimates, not measured Elisa layouts or speedups. The current graph
has collector `SourceInput`/`FunctionBodyFacts` callers and a resolver `NameLookup`
caller. These are distinct query paths; body-fact reuse still overlaps the existing
snapshot reuse path, and none has source-matched parity plus retained-edit timing
qualification. Profile each path separately before crediting a speedup.

The checked Zig revision's `AnalUnit` is a packed 64-bit kind/ID handle. Its
`DepEntry` uses a 64-bit depender handle and three 32-bit links; the dependee
identity is implicit in the typed dependency-head map. Elisa stores two 32-bit
query endpoints, three 32-bit links, and a 64-bit observed result generation per
edge (28 bytes before alignment). The outgoing dependency chain is singly linked
because replacement removes the whole chain; the incoming depender chain stays
doubly linked for O(1) unlink. Admission estimates 48 bytes per edge slot for
alignment headroom. Zig's layout remains a useful alternative if Elisa introduces a
typed dependency table. As additional callers are added, measure edge and index
capacity plus replacement and invalidation costs before changing the representation. The
source-level comparison and references are in
[`compiler_incrementality_reference_study/`](../../history/compiler_incrementality_reference_study/README.md).

Dependency deduplication still uses nested scans. Current `SourceInput` and
`NameLookup` callers pass no dependencies, and `FunctionBodyFacts` passes one
`SourceInput` dependency, so current fanout does not make those scans a measured
hot path; the 4,096-ID admission cap is a future bound. Preflight already
deduplicates the checked IDs, making the apply-side duplicate scan redundant
under its current private caller. If future queries record per-name or per-symbol
dependencies, measure the complete check-and-commit path and dependency-count
distribution before adding a scratch set. A more plausible near-term experiment
is a scalar 0/1 dependency-check path: preflight currently creates both
`dependency_ids` and `old_ids`, and `FunctionBodyFacts` checks its single source
edge during evaluation and again during validated warm-hit publication. Measure
the resulting scratch allocations and full retained-request time first; keep the
existing generic validation path for larger sets. The value pool is
append-only between graph clears. After each successful session snapshot store, the
publisher records the current source and cacheable function results; on failure it
clears and retries once, then leaves the committed semantic snapshot available to
the cold-safe path. Region allocator growth can retain prior backing buffers until
teardown, so the logical limit is not a hard RSS bound. Before treating graph hits as
a performance feature, qualify failure behavior across context-store failure, graph
overflow, and cold fallback; then measure the full publisher cost as well as sparse
and dense invalidation and dependency-deduplication costs. Graph-generation
exhaustion is fail-closed and permanently poisons that session's graph rather than
wrapping a handle generation back to an earlier value.

One graph optimization refreshes stale dependency generations when the
dependency IDs are unchanged. [`ifq_query_commit`](../../../src/semantic/incremental/incremental_function_facts.elisa#L3071)
sets `dependency_replacement_required` only when IDs differ and sets
`dependency_generation_refresh_required` for equal IDs with stale generations
and Green dependees. Changed IDs still run the cycle check and use
[`ifq_apply_dependency_set`](../../../src/semantic/incremental/incremental_function_facts.elisa#L2992)
to replace topology. Equal IDs use
[`ifq_refresh_dependency_generations`](../../../src/semantic/incremental/incremental_function_facts.elisa#L3038),
which validates the entire edge chain before updating each edge's
`observed_result_generation`; adjacency and incoming-chain generations remain
unchanged. If any validation fails, the graph fails closed. The earlier
`current-settled` semantic gate started before this helper was added. The later
source-hashed `frozen-a73ea` gate included it, but still reported compiler errors
in snapshot reanchoring and the semantic API, so this path has no passing build
qualification yet. Add separate generation-refresh and topology-rewrite counters, then
use a declaration-surface edit to verify refreshes without rewrites and measure
edge work plus full retained-request time. No timing result establishes a
speedup yet.

A later source-matched Stage1 seed on 2026-10-19 used source hash
`4109a3adab3cf74376f792a3d01f2f141065488eb7fae2bc3cf1def19b10fac6` and build-recipe
hash `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`. Its before
and after source and recipe content hashes and stat fingerprints matched, but the
Stage0 bootstrap compile exited with status 1. The log is
`/private/tmp/elisa-goal-rgn-seed.log`. Remaining region diagnostics include an
`input_source` escape into the exact-reanchor plan and escapes through the semantic
lookup session/context at `semantic_api.elisa:893` and
`elisac_source_probes.elisa:285`, plus wrapper lifetime errors in `semantic_api.elisa`.
The worktree has since changed, so this is a qualified failed attempt for that exact
source snapshot, not a qualification of the live tree or a Stage1 product. A second
pinned seed used source hash
`93ef7df21cf5c72be9e6e610036d0ef91d59c9df9a67b2bbcd49a3fbad73e58f` with the same
recipe hash; its before/after provenance also matched and it failed with the same
remaining plan and semantic API lifetime diagnostics. Its log is
`/private/tmp/elisa-goal-rgn2-seed.log`. The worktree advanced again after this run.

A later shared-tree seed captured source hash
`7566eae6e51ff8342d4b01846649df55191477e993107e60870a4b19ea0b11d8` and ended with
status 1; the log is `/private/tmp/elisa-goal-clean-seed.log`. Its post-run source hash
was `1b52569a1a433f75e141dc064d2cd17d40a5e6ad741645c018efe3a13956a56f`, while recipe
hash and stat fingerprint matched. The only source file reported as changed during
the run was `incremental_function_facts.elisa`. The captured revision had no IFC
plan-region diagnostic, but this does not qualify the later IFC source. Unchanged
`semantic_api.elisa` and `elisac_source_probes.elisa` still reported eight lifetime
diagnostics across their lookup-context and local-storage boundaries. This is mixed
source evidence, not a full-tree qualification.

The next seed captured source hash
`0084d187fd7441276329a705b3c7d2461e3681017446b5a0296d6001c73d8e94` and was
terminated with status 143 before producing an after-provenance file. Its log is
`/private/tmp/elisa-goal-ifc-annotated-seed.log`; the recipe fingerprint matched at
launch. During the run, live provenance showed source hash
`b2d193afa0a97cdc5c816874b61d43320c3dceaa9426f65637e2a002bbde404a`, with edits after
capture to `check_borrow_binders.elisa`, `semantic_api.elisa`, and
`store_through_summary.elisa`. This interrupted run provides no build qualification.

The report counts `eligible_bodies` and `matched_eligible_bodies` by unique
cacheable function record, so a body with multiple facts cannot inflate
eligibility. `visited` counts candidates passed through the collector walk,
including candidates rejected before `ifc_walk_body`; it excludes session bodies
whose facts were copied. `matched` counts exact body matches under a compatible
declaration surface. Exact-input session hits recompute the match flags for all
current cacheable records during reanchoring; they do not carry forward a prior
edit's match ratio. For sidecars those bodies were rescanned; `session=edit`
means at least one matching body actually reused in-process facts. `ga_walks_skipped` counts Global-authority body walks skipped.
`effect_source_bodies_skipped` counts function bodies whose repeated effect-source
scans were bypassed. `ungranted_panic_bodies_skipped` counts function bodies whose
bound-name collection and two panic-coverage body scans were bypassed.
`global_permission_axis_scans_skipped` counts Read/Write body collectors replaced
by current-fact projection or by an empty zero-fact result. Each eligible function
contributes two when Global-permission enforcement is enabled and the file has at
least one mutable global. Fact projection currently keeps bodies with local
bindings or nested control flow on the AST path. Each metric counts bodies or axes
once per pass, not individual helper walks. Any future
local-initializer products must be reported separately from function-body counts.

The current-source fact scan also allows `collect_effect_sources` to skip its
repeated body scans for a uniquely anchored, cacheable top-level function with
zero direct facts. This applies on cache hits and misses because the evidence is
recollected from the current AST; stale sidecar flags and names do not authorize
the skip. Duplicate or malformed anchors and unsupported bodies remain on the
cold path. The report counts these bodies as `effect_source_bodies_skipped`,
separately from `ga_walks_skipped`. A second Global-authority case consumes a
record only when every current fact is a direct call with no active grants. It
resolves all targets uniquely against the fresh function index before adding
edges, then skips that body's inference walk; the report walk remains cold to
preserve exact diagnostic locations. The same proof skips only the body-bound-name,
panic statement, and grant-coverage scans in `check_ungranted_panic`; effect-wrapper
indexing/closure, code generation, and linking remain on the full path. With
Global-permission enforcement enabled, verified current-source facts can skip
direct body scans for eligible top-level functions while retaining every function
slot for closure and row publication. A zero-fact record is usable only after the
current anchor, cacheability, and complete fact span checks pass; literal
`Stmt.VarDecl` bindings may occur in that lane. Fact-bearing records use the
restricted flat-body projection, while `=` assignments, nested control flow,
comprehensions, nested declarations, and unsupported expressions stay cold. The
direct checker control enables Global-permission enforcement, compares canonical
rows, and asserts axis-scan counters; the CLI control enables it with `# globals`
and asserts the same counter alongside the other pass counters. Runtime parity
for these updated controls is still pending a fresh Stage1 product. LLVM fragment
loading remains a separate later stage.

The Global-permission fallback has since replaced the old function-wide local
census with source-order binding stacks and branch/scope copies. Its expression
and call visitors now cover the previously listed `Expr.If`, match/catch guards,
call callee and argument, assignment-place, block, comprehension, and recovery
children. The incremental collector remains narrower: verified zero-fact records
can skip both Global axes, while fact-bearing records use a flat-body projection
and unsupported control-flow, contracts, comprehensions, or call shapes stay on
the cold AST path. Literal `Stmt.VarDecl` bindings can still occur in a verified
zero-fact body; they are not categorically cold. Keep the current-record,
cacheability, and fact-span checks ahead of every empty-fact shortcut. These are
source observations; the latest full Stage1 seed has not qualified them.

R69 source review found that a zero-argument `panic()` is recorded as `PanicSite`,
but the Global-permission projector treated that kind as a no-op even though the
cold call walker adds a conservative unknown-target edge. The current projector
now rejects `PanicSite` during its preflight pass, before appending any projected
edges, so both Global axes fall back to the cold body walkers. This is a
source-level soundness repair, not yet Stage1- or parity-qualified. The existing
`panic_only` fixture cannot exercise this projection path because it uses a
trusted block and does not call the function; a future parity control should use
a flat cacheable `panic()` body called from an ungranted caller, with both
Global.Read and Global.Write siblings, and compare cold, first-snapshot, and warm
diagnostics.

One cold-path semantic disagreement remains for plain `=` to an identifier.
The Global-authority walker treats it as a new local binding, while the separate
Global-permission write walker can infer `Global.Write` if the unbound spelling
resolves to a global. The incremental collector now keeps every plain
`Stmt.Assign(..., Assign, ...)` cold, regardless of target or RHS; this avoids a
cold/warm difference without deciding which pass matches Stage0. Re-admit this
shape only after a Stage0 oracle and binding-aware parity establish the intended
semantics.

The scoped Global call graph now tracks declaration slots, routes local or
computed callees through a conservative unknown edge, and closes effects with a
worklist. However, effect-row publication still calls `gp_push_source_row` with
the bare function name; `function_effect_refs` and the ungranted-call path also
look rows up by the leaf returned from `called_function_name`. Same-named
functions in separate modules can therefore share inferred Global rows after
the scoped closure. Preserve a scoped declaration key through publication and
lookup, and make the existing `Left::touch`/`Right::touch` parity fixture check
the published rows and caller diagnostics.

Two remaining cold precision limits are separate from cacheability. The Global
walkers traverse every `Stmt.Contract`, including proof/frame-only
`decreases`, `decreases*`, `invariant`, `changes`, and `preserves` that the
backend does not lower at runtime; filter those kinds to match runtime behavior.
They also analyze literal lambda callback arguments as executable even when a
known callee never invokes them. The incremental collector rejects these shapes,
so these are cold over-approximations, not warm-cache undercounts.

The function-value signature checker still collects fn-typed locals from nested
branches and loops into function-wide name/type arrays, then chooses the first
same-spelled entry when validating assignments. Shadowed function-typed locals
can therefore use the wrong declared effect row. Its separate site-check visitor
also covers only selected expression kinds. The fix belongs in a
scope-aware local-to-type map and a deliberate expansion of that visitor.
The AST now carries a `query_scope_id` on comprehension nodes and collection
comprehensions preserve their original opener `Pos`. The parser derives this
parse-local `u32` as `for`-token offset plus one, reserving zero for synthetic
nodes. The backend now derives scope IDs for query annotation rows and uses them for
comprehension emission, count, and extremum recognition. Semantic annotation
ingestion retains the raw `for`-token offset, while the resolver, all three
global-permission walkers, and the global-authority walker convert that offset to
the same parse-local ID and compare it with the AST scope ID; `Pos` remains for
diagnostics. This fixes the opener-versus-`for` join and same-line clause identity.
These semantic consumers still scan every binder row for each query and truncate
mismatched parallel offset/name arrays, so add a validated per-scope range index
and fail closed on malformed metadata. If
annotation tables merge parse units, qualify the identity by parse unit rather
than using an offset alone. Backend lookup also scans by scope. The leading
enumerate-query parser accepts a comma list of extra binders; codegen currently
supports one extra binder for the recognized enumerate form and declines larger
arities. Nested `for` clauses parse one binder, and nested lowering now declines
an extra binder on the leading clause before dispatch rather than dropping it.
Either lower every accepted binder or preserve explicit fail-closed handling for
unsupported arity and lowering shapes. IFC currently declines comprehension
bodies, so this is a cold semantic scope issue rather than a demonstrated
warm-cache undercount.

## Driver source context boundary

For each gate, `static generate` may replace the analyzed inputs. The existing
`report_src_ptr`, `report_tokens`, and `report_source_len` track that expanded unit;
the original input remains the source of header-based checking options. These are
two distinct inputs to cache validation: expanded program identity and original
policy configuration. Passing the original token stream beside an expanded AST is
not a valid reuse context. Early pymodule semantic gates use the same rule.
An environment path alone does not attest either source buffer.

A bound record must also prove exact current body-token equality and current
source-declaration membership. Matching a path, name, definition offset, and token
range is insufficient when bytes changed at the same offsets or synthetic callable
rows entered the authority inventory. Invalid or ambiguous binding takes the cold
checker path before any stored effect facts are applied.
