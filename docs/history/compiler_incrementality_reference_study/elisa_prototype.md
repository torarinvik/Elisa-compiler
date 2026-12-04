# Elisa prototype from this study

The study's initial worktree had a private query graph in
`src/semantic/incremental/incremental_function_facts.elisa`: session-scoped 32-bit query and
edge handles, exact owned keys and values, contiguous query/edge arrays, a free
list, forward plus reverse adjacency, and reusable invalidation scratch. Opaque
handles carry session and graph/request/context generations. Query evaluation
checks exact inputs, dependency identity, dependency result generations, and
Green status; commit replaces dependencies and propagates `PotentiallyDirty` only
when a canonical result changes. The session collector consults `SourceInput`
and `FunctionBodyFacts` nodes and publishes after the authoritative snapshot is
stored. A body hit still requires the old exact declaration-surface and body
proof, restores bytes from the graph after comparing them with the prior typed
facts, and falls back to the existing typed-fact copy on a graph miss. An Oct 18
update also connects `NameLookup` at `Expr.Ident`: the driver reacquires a request
context after collection, and the serial declaration-resolution walk checks the
cached `(known, module_only)` result before scanning global symbol chains. This
path remains opt-in and has no source-matched parity or retained-edit performance
qualification; graph publication, validation, surface copies, and payload
decoding add work. Other declared query kinds, including `FunctionSummary`,
`VisibleNameSet`, `TypeOf`, and `ConstantValue`, still have no callers. Do not
persist `DeclId`, `BindingId`, AST pointers, or `SymbolTable` rows as query
identity.

The current body-fact edge is still coarse: each `FunctionBodyFacts` query depends
on the request's `SourceInput`, and body reuse requires the entire declaration
surface to match. A change to an unrelated declaration therefore cold-scans
otherwise unchanged bodies. Reaching finer-grained invalidation needs a stable
owner manifest with add/update/remove handling, then body queries that record the
name, type, visibility, and other semantic reads that determined each result.
Dropping `SourceInput` without proving those reads would risk stale facts; first
separate body-local syntax fingerprints from declaration-surface dependencies.

A narrow first implementation can reuse the already committed direct-fact range
as an observed-fact inventory for a previously cacheable body. It is not a full
read manifest: it records emitted observations, but not every condition that
made the body eligible, negative/cold observations, or all owner-local shadowing
decisions. The current scanner emits `GlobalRead`, `GlobalWrite`, `DirectCall`,
and `PanicSite` only for supported nonlocal observations; it truncates staged
facts and marks the body uncacheable when it encounters unsupported syntax.
Recompute the current projections for those facts from a complete current
resolver view, not just the collector's top-level global and function-candidate
indexes. One `FunctionFactContext` query per body is a candidate layout: its
exact value can encode the owner's
header/signature and parameter names plus typed projections for that body's
observed names, keeping one graph edge per body instead of one per spelling.
Include parameter names because a body reading a mutable global can become a
local read after a signature edit even when the body bytes and global table are
unchanged. The current collector marks duplicate top-level function names
uncacheable; preserve that boundary until query and prior-record identities
distinguish overload signatures and duplicate headers. Direct-call projections
must cover global shadowing, imported and
nested visible members, externs, exact-name candidate multiplicity, and the
selected candidate's current eligibility. The current collector indexes omit
several of those resolver inputs, and `NameLookup` returns only `(known,
module_only)`, so neither is sufficient to authorize call-fact reuse by itself.
Until the full call target is represented, keep call-bearing bodies on the broad
gate. The current bounded experiment recognizes only one bare return whose
expression is a self-contained integer, float, string, character, or boolean
literal, with no local bindings or other statements; zero emitted facts alone
does not prove that shape. For this explicit complete-empty observation class,
`FunctionBodyFacts` uses an empty dependency list and needs no context node.
Every other body stays on the broad `SourceInput` edge until its complete read
manifest is represented. Collection and publication bypass the source-surface
gate only for this class, and the hit marker validates the empty dependency set
and exact body input without requiring a `SourceInput` generation. Separate
eligibility, restored-result, publication-skip, and commit counters expose this
route. Continue checking current owner uniqueness, header eligibility, and token
spans; a body becoming ineligible must stay cold. This skips only direct-fact
collection work: the compiler still parses the file and runs its full semantic
pipeline. Once the exact binding projection is proven, read/write-only bodies
can follow.
Malformed or unsupported manifests must retain the cold path. Evaluate a
context query against current resolver inputs before the body query when that
context is required, and bypass the whole-surface gate only when the manifest
and header projection are complete. Keep the existing typed-fact fallback gated by exact
declaration-surface equality unless it is also validated against the complete
current projection; otherwise a failed graph refresh could replay stale facts
across an unrelated-looking surface edit. Preserve the current transaction
boundary: evaluate existing contexts during collection, but stage new context
values request-locally and commit them only after `ifc_session_store` succeeds;
then publish body queries against the committed context handles. A cold scan
must rebuild its context from the final current direct facts. Exact-source early
hits can reuse existing context handles only when they validate as current; a
missing or stale context must not authorize body reuse. The first request after
changing the body dependency shape should cold-scan and publish the new context.
The retained-session benchmark has an unrelated declaration-surface edit.
Graph-on should reuse unchanged complete-empty queries across that edit while
SourceInput-dependent bodies remain invalidated. Add separate controls for
parameter shadowing and changes to referenced globals or call targets before
claiming fine-grained invalidation.

The latest isolated context prototype has two rollout blockers from static
review: its publisher returns on an oversized `SourceInput` before selecting
per-body dependencies, so a fitting context-only body cannot be published; and
its generic eligible/restored counters cannot distinguish complete-empty-owner
context restores from snapshot fallbacks. Keep source-cap failure local to
broad-dependency bodies, then add dedicated eligibility, context-restore, and
fallback counts plus a declaration-edit control before evaluating the 5%
semantic-work gate. This is prototype review evidence, not a result from the
shared source tree or a benchmark.

The shared graph publisher now separates predictable admission from retryable
graph-capacity failures. `SourceInput` is optional for the complete-empty class,
and a request whose surface key/value does not fit can still publish fitting
complete-empty bodies. Before interning each body key, the publisher checks the
combined body-input and canonical-result size against the shared value-pool
limit; an over-budget body is skipped locally instead of clearing and retrying
the graph. These paths are present in the current source, but remain
unqualified until a fresh source-pinned semantic compile and paired
transition/surface-edit runs complete.

The collector's current indexes are not yet a complete resolver projection:
they are built from top-level functions, globals, and aliases, while the AST and
resolver also represent imports, modules, scoped declarations, externs, and
visible module members. A per-body context built only from those local indexes
must either prove those other declarations cannot affect each accepted read or
mark that body cold. `NameLookup` can help describe current per-spelling
visibility, but its existing `(known, module_only)` result does not establish
direct-call candidate identity or eligibility by itself.

The Global permission fallback has since closed the previously listed visitor
gaps: it tracks locals in source order and branch scopes, visits executable
children including calls in callees and assignment places, handles runtime
contract expressions, and scopes match/comprehension binders. The visitors
currently traverse every `Stmt.Contract` without filtering proof/frame-only
kinds; exclude `decreases`, `decreases*`, `invariant`, `changes`, and
`preserves` to match the backend's runtime lowering in
[`codegen_stmt_expr.elisa`](<../../../src/backend/statements/codegen_stmt_expr.elisa#L22>).
Its direct-call graph now
resolves qualified names with module scope, rejects same-scope overload sets it
cannot disambiguate, and uses a conservative unknown-call edge for unresolved
targets. Effect closure uses reverse adjacency and a worklist. These are source
changes only; the current Stage0 seed has not yet qualified them.

The graph's module identity is still lost when rows are published: `gp_push_source_row`
stores each owner as a bare function name, and `function_effect_refs` plus the
ungranted-call path look rows up by `called_function_name`'s leaf spelling.
Same-named functions in different modules can therefore share inferred Global
rows downstream even when closure used distinct declaration slots. Preserve a
scoped declaration key through publication and lookup, or keep ambiguous uses
conservative until that path is migrated. The `Left::touch`/`Right::touch`
fixture should verify that a pure right-hand function stays pure. See
[`gp_push_source_row`](<../../../src/semantic/effects/global_authority/check_global_permissions.elisa#L1236>),
[`function_effect_refs`](<../../../src/semantic/resolution/types/resolve_types.elisa#L620>),
and
[`called_function_name`](<../../../src/semantic/effects/grants_and_permissions/check_ungranted_panic.elisa#L21>).

The snapshot DirectCall fact remains narrower than that AST path: the collector
admits only zero-argument direct calls to a bare identifier. Qualified calls,
calls with arguments, and callback-shaped arguments stay cold and run through
the fallback on cold and warm requests. This avoids a warm-cache undercount, but
the fallback conservatively treats literal lambda arguments as executable when
inferring caller effects, even if a known callee never invokes the callback;
that is a remaining precision question. Same-scope overload resolution also
falls back to the unknown edge because the Global graph does not have argument
types. Keep these boundaries explicit when interpreting inferred Global rows.
The function-value signature checker still flattens typed locals from nested
branches and loops into function-wide name/type arrays; assignment validation
chooses the first same-spelled entry, so shadowed function-typed locals can be
paired with the wrong declared row. Its separate site-check expression walk
also handles only selected expression forms, so function values inside other
containers may escape those checks. Keep the local-to-type association
scope-aware and extend the expression visitor deliberately. Separately, the
Global walkers now distinguish `=` local bindings from `<-`/compound writes
and route local or computed callees to conservative unknown-call edges instead
of a same-named top-level function. The remaining cold Global precision issues
are that callback lambda arguments are treated as executable and all contract
kinds are traversed, including proof/frame-only expressions that the backend
does not lower at runtime. These source-level behaviors can affect diagnostics
or inferred rows independently of cache reuse. For any cross-request facts,
prove binding ownership inside the current request and project it to stable
module/name or declaration keys plus the relevant mutability/type/eligibility
facts. `DeclId` is explicitly table-lifetime only, so never serialize its raw
ordinal as a cross-request query key; keep unsupported projections cold. See
[`check_global_permissions.elisa`](<../../../src/semantic/effects/global_authority/check_global_permissions.elisa#L537>)
and
[`check_fn_value_effect_row.elisa`](<../../../src/semantic/effects/grants_and_permissions/check_fn_value_effect_row.elisa#L903>).
The binding-ID lifetime is documented in
[`binding_identity_types.elisa`](<../../../src/semantic/symbol_table/binding_identity_types.elisa#L4>).

The AST now carries a `query_scope_id` on comprehension nodes and collection
comprehensions preserve their original opener `Pos`. The parser derives this
parse-local `u32` from the `for` token offset plus one, reserving zero for synthetic
nodes. The resolver, all three Global-permission comprehension walkers, and the
global-authority comprehension walk capture that ID and compare it with the same
offset-to-ID conversion for `__query_binder` annotations, so an opener position no
longer has to equal the binder's `for` offset. The semantic table still stores
binder offsets and names in parallel arrays; each query in these consumers scans
the full table and silently limits itself to the shorter array if those pools
differ. Replace that scan with a validated per-scope range/index and treat a
malformed pool as invalid rather than truncating it. The backend now keys query
heads, guards, explicit owners, parallel mode, and extra binders by scope ID, rejects
malformed metadata, and declines extra-binder arities/shapes it cannot lower. Its
lookups also scan full side tables, so it needs the same sparse scope-range treatment.
Qualify the identity by parse unit if annotation tables combine files. IFC currently
declines comprehension bodies, so this remains a cold semantic scope issue rather
than a demonstrated warm-cache undercount. See
[`parser_expr_query.elisa`](<../../../src/parser/expressions/comprehensions_and_queries/parser_expr_query.elisa#L125>),
[`resolve_expr_walk.elisa`](<../../../src/semantic/resolution/names/resolve_expr_walk.elisa#L633>),
and
[`check_global_permissions.elisa`](<../../../src/semantic/effects/global_authority/check_global_permissions.elisa#L106>).

The zero-fact shortcut in `gp_axis_facts` is guarded by
`incremental_current_body_record_index`, which rejects non-cacheable records
and malformed fact spans. An unsupported body therefore falls back to the cold
visitor rather than being treated as a complete empty manifest. Keep that
cacheability/span guard in place if the projection is refactored; this boundary
was confirmed by source review, not a dedicated runtime control. See
[`incremental_current_body_record_index`](<../../../src/semantic/effects/grants_and_permissions/check_ungranted_panic.elisa#L305>)
and
[`gp_axis_facts`](<../../../src/semantic/effects/global_authority/check_global_permissions.elisa#L1143>).

That guard does not prove that every admitted zero-fact record is complete. The
collector previously accepted plain `=` to a bare identifier with a literal RHS
as a local. Names may resolve through globals, modules, or imports, and the
Global-permission and Global-authority walkers disagree about fresh identifier
targets. A translation-unit global-name index cannot resolve every such target.
The live collector now keeps every plain `Stmt.Assign(..., Assign, ...)` cold,
regardless of target or RHS; literal `Stmt.VarDecl` bindings remain independently
eligible. This is a conservative cache boundary, not a decision about assignment
semantics. Re-admit this shape only after a Stage0 oracle and binding-aware
source-order classification establish parity. Add cold-path parity for mutable
global, module/import, and local-shadowing cases before widening the assignment
lane. See
[`ifc_walk_body`](<../../../src/semantic/incremental/incremental_function_facts.elisa#L980>)
and
[`gp_body_writes`](<../../../src/semantic/effects/global_authority/check_global_permissions.elisa#L537>),
[`check_global_authority.elisa`](<../../../src/semantic/effects/global_authority/check_global_authority.elisa#L2607>),
[`all_globals` collection](<../../../src/semantic/incremental/incremental_function_facts.elisa#L1359>).

The resolver context is explicitly reacquired for each semantic request because
query handles are session/request/context-generation bound; handles stay out of
the portable snapshot. The first consumer is intentionally the serial
`Expr.Ident` walk in `resolve_expr_walk`; `name_known` also serves region, flow,
value-block, and where-scope paths, which are not covered. Keep `ga_resolve`
separate because global-authority inference has its own scope/import search and
dependencies.

One future graph-scaling concern is invalidation fan-out. `ifq_mark_reverse_closure`
starts a new visitation generation for each root, so multiple changed roots with
overlapping downstream dependents can revisit that shared closure. Zig's
`markTransitiveDependersPotentiallyOutdated` recurses when a unit first enters
`potentially_outdated`; later roots update its pending-dependency count without
walking its dependents again. Stage1 now has a resolver `NameLookup` consumer in addition to collector queries,
but no current profile establishes this fan-out as a hot-path cost. The paired
runner compares graph-off/on classification-chain visits on retained requests;
the total hit counter can still include same-request duplicate callee
classification. Once additional read-site dependencies are connected and
measured, consider a multi-root invalidation pass or request-wide visitation
set, preserving `Dirty` over `PotentiallyDirty` and dependency-generation checks.

The Core name-selection adapter in `src/semantic/incremental_lookup_query.go`
is separate from the live Stage1 resolver path. Core production expression
analysis still invokes `lookupVisibleGlobal` and `lookupVisibleType` directly,
while the adapter is called from tests. Its `lookupSelectionInputs` builder
also regenerates the candidate list and performs current symbol/visibility
lookups before query evaluation. That can validate the selection recipe, but it
does not yet avoid the Core resolver work it models. The smallest useful
integration point is after declaration collection completes and before body
analysis: publish or diff shared exact facts keyed by lookup domain and
qualified name, then let the production evaluator lazily walk candidates in
existing order and read those facts until it finds the winner. It should return
only the canonical selected name and rebind it through the current symbol, type,
or permission table. Missing names must be recorded as dependencies; publish
visibility and alias facts, and preserve present-but-nil global bindings.
Earlier declaration-phase lookups should retain the cold map path.

Selection alone does not remove every related scan. A successful bare value
lookup is followed by wildcard-`using` ambiguity detection, and a failed type
lookup can scan candidates again to diagnose an inaccessible private name.
Those need compatible query facts/results or explicit cold fallbacks. Preserve
local shadowing and the separate enclosing-member lookup rules. The session
database retains inputs and tombstones until removed, so production integration
also needs active query/input retirement or a bounded reset policy as names and
contexts change. Each root evaluation takes the database gate and encodes its
key; an Analyzer-local memo can avoid repeated same-request evaluations, while
batching adaptive resolver reads would require a prepass. Measure these costs
and verify that hits skip the original map probes before claiming acceleration.
The current Core baseline is already a cheap `Symbols` map probe per candidate
(`globalScope` has no parent) and memoizes candidate lists per Analyzer. A
first-candidate hit is therefore especially unlikely to repay a graph query and
the required current-object rebind; prioritize repeated same-request reads or
long candidate-miss prefixes only if profiles show they are material.

A first resolver-coverage audit also found correctness-sensitive direct reads
that should be reconciled before claiming a unified NameLookup path. User-written
type-name classification has direct-first probes in `analyzer_generics.go`,
`analyzer_type_constructor_calls.go`, `analyzer_surface_types.go`,
`analyzer_resolve_types.go`, `analyzer_func_types.go`,
`analyzer_where_refinements.go`, `analyzer_decl_structs.go`, and
`analyzer_region_polymorphism.go`; these can bypass namespace/`using` precedence
or private visibility and can affect type construction or generated region
signatures. `analyzer_foreign_enum.go` already performs visibility-aware lookup
but retains an exact-name fallback with the same risk. After normal expression
resolution, `function_sink_analysis.go`, `optimization_call_facts.go`,
`analyzer_expr_call_args.go`, `region_store_flow_summary.go`,
`region_store_scan_param_writes.go`, `analyzer_storage_view_origins.go`,
`analyzer_param_retention.go`, `progress_safety.go`, and
`analyzer_ensure_reflexive.go` contain bare-global or bare-name fallback reads;
where possible these should consume the canonical resolved symbol rather than
resolve a second spelling independently. Treat these as staged coverage work,
not as evidence that a generic name-selection query can replace every read.

Some direct reads intentionally answer a different question and should remain
separate: `::`-syntax diagnostics test raw namespace membership,
declaration/exports code checks conflicts for the exact name being defined,
trusted-runtime checks verify exact APIs, and rebinds of an already selected
canonical symbol are correct. `extension_methods.go` enumerates and ranks an
overload set, so a first-visible-name query cannot replace it. Likewise,
permission declaration and include-graph traversals are distinct from user
permission-reference selection. Keep the current specialized semantics and
share a selected binding only where the read truly means ordinary source-name
resolution.

The current body-query evaluator now accepts the snapshot byte span and its
already computed body hash. It checks span bounds, uses the fingerprint only as
a prefilter, and still compares exact bytes before a hit. This removes the
evaluation-time temporary body copy and duplicate body hash on a hit; a miss
still copies owned input bytes before query commit. The collector also performs
an exact comparison against the prior snapshot before query evaluation, so
matching bodies may still incur two exact byte walks after snapshot hashing.
Restored-fact counts alone do not show the saved work; measure the full
retained-edit path before claiming a speedup.
Publication also checks request-local restored-body markers. Collection appends
these in function-record order, and publication now lower-bound searches by
record index instead of scanning all markers for every cacheable body.

The compile-session still runs the canonical semantic pipeline after collecting
these facts: `run_semantic_gate_incremental_with_session` passes the snapshot to
`run_semantic_gate_with_snapshot`, which invokes
`check_full_diagnostics_with_incremental_snapshot` and rebuilds the semantic
table through `check_full_into_pipeline`. That pipeline resolves declarations,
runs its parallel pass batches, and calls whole-file checkers; the snapshot only
lets selected walks and projections skip work. Thus
`function_body_facts_restored` counts restored collector facts, not body
semantic analyses or diagnostics avoided. Existing `sem:*` phase timers can
identify which full-pipeline work dominates a retained edit before query
results are persisted at those read sites.

The dense query-node field sequence is estimated at about 112 bytes with
conventional 64-bit alignment after narrowing its six pool spans to `u32` and
including incoming-chain validation fields; the corresponding `usize`-span
sequence would be about 136 bytes. Admission still budgets 128 bytes per node to
include index overhead. The edge
fields total 28 bytes and likely occupy 32 bytes with
8-byte alignment; admission budgets 48 bytes. These are source-level estimates,
not measured object layouts or speedups. The graph already uses compact handles
and pooled records, so measure the checked-u32 span change and evaluate an
implicit dependee only as separate experiments. Zig's packed `AnalUnit`, stable
tracked instruction IDs, and pooled `DepEntry` provide design references, not
proof that a wider structure-of-arrays rewrite would help Elisa.
