# Current production integration boundary

The driver supplies the exact source bytes and token stream that produced each AST,
plus a stable source-unit identity. For expanded `static generate` input, the AST,
source, and tokens come from the expanded frontend result; policy headers continue
to come from the original source. Early `pymodule` gates use the same pairing.
Without stable identity, the driver resets any session and runs the ordinary cold
semantic gate. An empty cache directory disables sidecars; a host that retains an
opaque session can still use the session-aware entry point. The opt-in
`semantic-session` and `compile-session` commands are persistent hosts;
`compile-session` keeps one authoritative source snapshot per epoch and resets it
when request identity changes. Ordinary one-shot compile commands remain stateless.

In ordinary one-shot CLI compilation, the session-disabled wrapper does not consume stored
facts as authority effects. It rescans each supported body from the current AST
and rebuilds current anchors; sidecar cacheability and fact counts cannot
authorize a skip. The driver also exposes a session-aware internal entry point
that accepts only the opaque Semantic-owned session type. Its session operation
decodes private state and can reuse trusted in-process facts after checking the
exact declaration surface and unchanged body tokens. The opt-in semantic-session
and compile-session hosts retain that session across requests; ordinary one-shot CLI
calls still use the disabled wrapper. A freshly scanned, cacheable zero-fact record can skip Global-authority walks,
effect-source scans, panic-coverage body scans, and Global-permission body-axis
collectors only at a unique top-level definition offset. Direct-call-only records
can also seed Global-authority inference after fresh target resolution.
Global-permission axes project direct facts for flat fact-bearing bodies without
local bindings. Collection still appends every function slot, then closes the
call graph and publishes rows. Panic coverage
still builds its annotation and concrete-wrapper indexes and traverses the
declaration tree. Local reference writes, nested blocks, parenthesized
expressions, duplicate anchors, and unsupported syntax stay cold. Global-authority
replay also stays cold for the whole unit when inline-grant annotations are present.
Ordinary one-shot CLI compilation still rescans every candidate body and recomputes semantic
diagnostics; it does not replay results. In the opt-in session host, only the
self-assignment linter currently replays complete rebound diagnostics; all other
semantic diagnostics are recomputed. The current serialized controls cover body edits, semantic-option
changes, a valid-checksum forged sidecar, and corrupt cache data, but the expanded
current-source skip and tighter eligibility are covered by the passing
`test/parity/incremental_compilation/control_scripts/incremental_ga_cache_control.sh` control. Dependency-change
invalidation and whole-source latency remain separate qualification work.
Dependency-change invalidation remains to be added before eligibility expands. The manual
`INCREMENTAL_SEMANTIC_ENGINE_VERSION` must be bumped whenever changes can alter
collector eligibility or the meaning of facts consumed by replay.

The current compile-session control has no global declarations, so
`check_global_permissions` exits before `gp_project_direct_facts`; it does not
exercise Global.Read/Write projection or direct-call effect closure. Add a separate
current-source parity case with a mutable-global read/write and a caller edge, and
compare cold/warm diagnostics plus canonical rows before treating those counters as
consumer coverage.

This trust policy sets a hard limit on sidecar reuse: exact body equality proves
that a cached record names the current body, but it does not prove that the
record's semantic observations are true. A checksum detects accidental damage;
it does not authenticate those observations. In the driver path, disk sidecars
therefore require current-source recollection before their facts can affect
checker behavior. The low-level checker bridges accept snapshots and have a
trusted-caller contract; the type system does not prevent other Semantic API
callers from passing decoded sidecar data to them. The current driver obeys this
contract. The opaque session API supplies a separate process-local provenance
boundary: only
Semantic can create or advance the session state, which stores facts emitted by
the current collector and checks exact options, include identity, declaration
surface, and body tokens before reusing them. That
boundary is exercised by the opt-in semantic-session and compile-session hosts,
but their protocol and request-lifetime behavior still need end-to-end controls. Ordinary one-shot CLI
compilation continues to recollect. Do not treat a body hash, schema check, or
structural validation alone as a substitute for session provenance.

## Typed semantic query graph status

`IncrementalSemanticSession` now contains a typed query graph with private key
lookup, exact-byte evaluate/commit, dependency replacement, and invalidation
operations in `src/semantic/incremental/incremental_function_facts.elisa`. Handles carry a
session cookie plus graph, request, and committed-context generations, so a handle
cannot be reused across a reset, graph clear, graph-using request, session, or
committed-context change. The exact-source collector fast path currently returns
before `begin_request` and does not touch the graph; any graph use on that path must
advance the request generation first. Evaluation
checks exact input bytes, the dependency set, dependency result generations, and
Green status; commit requires Green dependencies and publishes a query as Green
only after the canonical result and dependency edges are stored. A changed result
marks its reverse dependers potentially dirty, which can return to Green when their
dependency results are unchanged.

Evaluation checks only direct dependencies and requires them to be Green already.
Callers for a deeper graph must evaluate dependencies bottom-up; there is no recursive
try-mark-Green operation. Query keys, inputs, results, and dependency sets also need
complete, versioned serialization from any future semantic caller. The graph API does
not infer missing context from the current AST or symbol table.

This remains an unqualified private prototype, not a production query engine. The
session collector checks cached `SourceInput` and `FunctionBodyFacts` results. A body
query reuse for an ordinary body is attempted only after the trusted prior snapshot
proves an exact declaration surface, cacheable prior record, and exact body match.
The `complete_empty_body` exception and a successfully scanned prior zero-fact
record can reuse a graph query after the exact body match without trusted
whole-surface admission. A body hit decodes canonical query bytes into the current request snapshot, validating each fact against the
previous snapshot's typed facts before it bypasses the body walker.
For ordinary bodies, this query path is an overlay on the existing typed-snapshot
reuse: the graph lookup requires the same exact prior body/surface admission and
checks its decoded facts against the prior typed record; a graph miss falls back to
copying that same record under the same gate. It therefore does not yet demonstrate
additional body-fact extraction skipped versus graph-off. The `complete_empty_body`
syntax path skips collector scanning independently of the graph; the prior
zero-fact path also skips a scan using the successful typed record even when the
graph misses. Treat graph counters as routing/revalidation evidence until a
graph-only path demonstrates additional analysis work avoided.

A resolver `NameLookup` query is connected at `Expr.Ident` classification: the
driver reacquires a request context after collection, and the serial
declaration-resolution walk checks the cached `(known, module_only)` result before
scanning global symbol/member chains. Key
schema 2 stores only current module and exact name; input schema 4 packs six boolean
surface facts into one flags byte and stores only the two result-relevant counts:
non-module symbol count and member-row count. The total same-name symbol count is
omitted because the resolver classification does not read it. The logical input is
13 bytes (schema, flags, and two 32-bit counts); this source change still needs a
source-pinned build and parity validation. The session-local
graph resets when identity or options change. After declarations, aliases, imports, and region annotations
are collected, the first eligible unbound name-classification read lazily builds a
collision-safe exact-spelling surface index. Requests with no eligible reads skip the
O(import annotations + symbols + members + regions) pass; any request that reaches one
still pays that setup because the builder first reconstructs imported-module and
imported-member sets from the import annotations, then indexes the declaration surface.
The request context memoizes the build attempt, including failure, so unsupported
surfaces use the cold classifier without repeating the prepass. The input
records non-module symbol count and module-member row multiplicity; total same-name
`symbol_count` is omitted because neither classification formula reads it. It also
records module presence, imported visibility,
current-module membership, region-name presence, the `name_indexed` gate bit, and the
forced-builtin class. This preserves the existing visibility/count rule while giving
negative names stable all-zero surface facts. NameLookup has no `SourceInput` edge; the
SourceInput handle remains a request-generation guard. Unrelated declaration changes can
leave a name query green, while additions/removals, aliases, visibility, current-module,
and region changes update the matching input. The resolver checks lexical bindings before
querying; on a miss it passes that known local miss and the indexed region fact to the cold
classifier. If the index is unavailable or fails completeness checks, it skips the query
and uses the cold classifier, including its region-name scan. The ordinary
`resolve_declarations` wrapper uses a disabled context, so it remains on that path.
This input is complete for the current resolver because its symbol and module-member rows
come from the parsed expanded unit, while imports contribute visibility annotations and
aliases over rows already in that table; this path does not read an external module
interface. If interface summaries become resolver inputs, they must be explicit query
inputs or the lookup must fall back cold, since `SourceIdentity` records include paths and
edges rather than external-file contents. The surface-index changes have source review
only; no build, parity run, or benchmark has verified them.
This can reuse classification across body-only edits because the declaration surface
omits function bodies, while every declaration-surface change invalidates all these
name queries. The resolver still performs the indexed chain walk on misses.
For ordinary cacheable bodies, each `FunctionBodyFacts` node still depends on the
whole `SourceInput`, whose value includes the declaration surface and options. A
declaration change can therefore make those body queries non-green even when an
unrelated function body and its facts are unchanged. The same broad surface match
also gates prior-snapshot reuse for ordinary bodies; if the surface differs, the
collector cold-scans those candidates.

There are two source-independent body-fact cases, with different proofs. A
supported body containing exactly one `return` of an integer, float, string,
character, or boolean literal is marked `complete_empty_body` directly from its
AST shape, before the fact walker runs. Separately, a retained-session record may
be classified as a source-independent zero-fact body after a successful completed
fact scan has proved it cacheable with zero direct facts. Reusing that record requires the
current header to remain supported, the body bytes to match exactly, and the
prior fact span to be valid. This can cover a multi-statement literal-only body
or literal local declarations that do not have the closed `complete_empty_body`
shape. A zero fact count by itself is not the proof; an incomplete or rejected
walk cannot enter this class.

Both cases can reuse direct-fact results without a `SourceInput` dependency.
Only the prior `zero_fact_body` proof skips the broad declaration-surface gate
for a non-`complete_empty_body` body; a new body with no prior proof is scanned
on the ordinary path before its result can be published without that edge.
These shortcuts cover direct-fact collection only. Parsing, type checking,
diagnostics, and the normal semantic pipeline still run. The query graph has not
yet shown additional end-to-end body-work savings over the typed-snapshot path.

The next useful graph step for non-empty bodies is to record the actual name observations used by the fact
walker as dependencies, scoped to the canonical direct facts this syntax walk
emits. For `GlobalRead`/`GlobalWrite`, record mutable-global membership plus the
owner's local/binder shadowing; this walk does not inspect all-global presence on
that path. For zero-argument `DirectCall`s, capture resolver-visible shadowing
and candidate selection/eligibility, including imports, modules, extern/scoped
declarations, visibility, and added or removed names. The collector's local
`all_globals` and function-candidate arrays do not cover that complete lookup
surface, so they cannot alone authorize reuse. Preserve the builtin-versus-call
classification for `panic()`. These projections must come from a complete current
resolver lookup surface; otherwise retain the `SourceInput` dependency and
cold-scan. Semantic resolution and type checking still run on the current
AST/SymbolTable, so a signature change that does not alter walker eligibility or
direct-fact bytes need not invalidate this query. Preserve namespace-wide
dependencies where uniqueness or all-name enumeration matters, and the
whole-surface dependency as a conservative fallback whenever extraction is
incomplete or syntax is unsupported. Relax the broad surface gate only for an
exactly matched body record whose complete observed dependency set revalidates.
Retained-session controls should keep body bytes unchanged across these transitions
and compare cold/warm full diagnostics, canonical inferred rows, and body-reuse
versus-rescan counters: an unrelated declaration leaves the body green;
adding/removing a referenced global or call target invalidates only its users;
renaming an owner parameter so a fixed body identifier changes from local to
mutable-global resolution invalidates that fact; a referenced global changing
mutable→readonly→mutable invalidates and then restores the read fact; and adding or
removing a same-named global shadows or reveals a zero-argument call as the resolver
does. Include callee eligibility/effect-row changes as well as declaration-class
collisions in the call tests. The following is a proposed retained-session control;
the existing include-body unresolved-name transition in
`test/parity/incremental_compilation/control_scripts/incremental_semantic_session_control.sh` is narrower and does not
cover this callee/row/effect combination. Change a previously supported callee
to unsupported nested flow while adding a `Global` access and an ungranted
panic/effect call. Require cold/warm diagnostics and inferred-row parity, prove
an unaffected sibling remains reusable, and require the changed callee to take
the current-AST cold scan so no prior typed facts survive the eligibility
transition.
Do not persist request-local declaration IDs or handles in those dependencies.

`complete_empty_body` remains the first, closed AST-shape exception: one bare
`return` of a self-contained integer, float, string, character, or boolean
literal, with no local bindings, grants, calls, identifiers, or additional
statements. It is recognized before scanning. A separate retained-session path
uses the current scanner's successful prior result: the prior record must be
cacheable, its body must match byte-for-byte, its direct-fact count must be zero,
and its fact range must be in bounds. The current header must remain supported,
and the active session's semantic fingerprint, generated-input mode, options,
and identity must still match. This completed scan is the proof that the body
emitted no declaration-sensitive direct facts. It can include additional
literal-only statements or accepted literal local declarations. A current cold
scan can publish a cacheable zero-fact body without a `SourceInput` edge, but it
cannot authorize prior-record reuse until a later exact-body request. A bare zero
count without a successful cacheable scan and valid span never authorizes
an empty dependency set.

The scanner remains fail-closed: local/parameter identifier reads, declaration
lookups that are not represented by direct facts, unsupported syntax, and
incomplete scans stay non-cacheable and use the ordinary `SourceInput` path or
cold semantic fallback. Neither source-independent class caches type checking
or diagnostics. The `zero_fact_body_*` report counters describe collector-side
proof, restore, and publication routing separately from `complete_empty_body_*`;
if final declaration-surface projection fails, the collector invalidates all
body records and suppresses graph publication even if an earlier scan or restore
count was recorded.

For the current collector, keep the first dependency manifest scoped to observations
from bodies that are already cacheable. `ifc_walk_expr` rejects absent/readonly
globals, owner-local-shadowed names, ambiguous calls, and unsupported call targets,
so those bodies already take the cold path; negative/ambiguous lookup edges are
needed only if a later change broadens eligibility. Include the current owner
parameter/local-shadowing projection for each recorded identifier or zero-argument
call: adding a parameter with the same spelling can change whether the walker emits
a global fact while the global's own projection stays identical. The body query key
is currently path plus function name, so add the owner's current eligibility result
and ordered parameter/binder names before relaxing the whole-surface admission gate.
Eligibility depends on unique-name status, alias-aware return-type support,
defaults, generic/inline-grant status, and valid source spans; encode these observed
facts canonically rather than relying on raw header text alone. The current
uniqueness check only rejects duplicate top-level `Decl.Func` names; it does not
establish uniqueness against resolver-visible extern, nested/module/scoped, or
imported candidates. Keep such calls cold until the current callable-resolution
inventory is complete, and add same-name collision tests across those declaration
forms. Collect or precompute the
complete body dependency set before query evaluation; later resolver `NameLookup`
hits cannot validate an earlier body-fact query. If extraction is incomplete or
over budget, retain `SourceInput` and cold-scan.

Projection precision matters when this manifest is implemented. For this walker's
`GlobalRead`/`GlobalWrite` observations, `ifc_walk_expr` checks owner locals and then
membership in `mutable_globals`; it does not consult `all_globals` on that path.
Therefore the minimum global projection for those facts is mutable-global membership
plus the owner's parameter/local-shadowing context. Keep a separate `all_globals`
shadow check and exact candidate multiplicity/eligibility projection for `DirectCall`
resolution. Adding `all_globals` presence to every global-read projection would be
sound but would invalidate bodies on declaration changes the walker does not observe.
The current candidate census only enumerates top-level `Decl.Func` and global
`Decl.Const`; it does not by itself represent resolver-visible `Decl.Import`,
`Decl.Module`, `Decl.Scoped`, or `Decl.Extern` names. Do not let a
`DirectCall` context turn green from those local arrays alone unless resolution
rules prove the omitted declaration forms cannot affect selection. Include their
current visibility/uniqueness effects in the canonical projection, or retain the
whole-surface/cold path. Add same-name add/remove controls for each declaration form.
An unchanged import line also does not prove that its provider's contents stayed
the same. A `DirectCall` through an imported/module provider needs that provider's
stable identity and revision/content in the context, or a current resolver-visible
callable projection; if neither is available during collection, keep that call cold.

Graph reuse must also refresh saved projections, not merely rebind old dependency
IDs: dependency checks validate edge status and result generations but do not
recompute a name query's input against the current translation unit. Persist a
bounded, validated prior edge manifest, reevaluate each referenced name/call
projection in the current request, then pass those current handles to the body
query. On a body miss, rescan it and commit the replacement dependency set.
Malformed edges, cap overflow, unsupported projections, or incomplete extraction
must cold-scan (and poison the graph if required) before publication.

To limit dependency-edge fan-out, an alternative is one per-body
`FunctionFactContext` query. Build its canonical input from the validated prior
fact manifest, the current projection for each observed fact, owner eligibility,
and the owner's parameter/binder names; evaluate it before `FunctionBodyFacts`,
which depends on that single context node. Unrelated declarations then leave the
context bytes unchanged, while a changed observed projection dirties the body
through the reverse edge. Keep exact length-delimited bytes and collision-safe
equality. On a body miss, cold-scan and publish the refreshed context and fact
result together. This still requires a complete current changed/removed-name
manifest from the compiler adapter; the generic frame/catalog layer cannot infer
omitted declarations or attest that its enumeration is complete.
When a stable function key becomes ineligible because its body or header changed,
do not skip context publication while leaving the old context node Green. Commit a
canonical ineligible context result for that key, or explicitly stale the prior
context/body node before skipping publication, so a later request cannot reuse
facts from the previously eligible version. Stage current context bytes during
collection and publish only after the replacement snapshot stores successfully.
A fresh session or sidecar without a complete validated prior manifest must take
the cold scan; it cannot infer context equality from old fact record offsets alone.
Collection and publication must use the same dependency set. The current publisher
uses `[SourceInput]` for ordinary cacheable bodies and no dependency for
`complete_empty_body` or a successfully scanned zero-fact body; its request-local
hit marker records that dependency mode. Validation checks the source result
generation for ordinary bodies and requires zero dependencies for either
source-independent case. All currently publishable records still require valid,
bounds-checked declaration-surface metadata. As additional dependency classes are
added, carry their validated classification through the request snapshot or
recompute it from the same complete manifest at publication, and assert the
committed edge set in a control. Prefer one deterministic dependency builder for
collection-time evaluation and post-store publication; retain request-local
projection evidence separately from handles, then reacquire handles under the
committed graph generation.

That broader dependency-policy mechanism remains future work. The
`complete_empty_body` and scanner-proven zero-fact exceptions can be collected
without an admitted `SourceInput` and published without that edge, even when the
encoded source value exceeds its per-value cap. They still require valid
declaration-surface metadata and spans; ordinary bodies remain gated by the
`SourceInput` path. A source-value cap miss alone no longer prevents these
source-independent nodes from publishing or requires a graph clear. Keep
predictable misses for future context queries local; clear and rebuild only for
actual aggregate-capacity or structural failures.

Query-value capacity is part of this dependency policy. A valid source surface
whose `SourceInput` key or value exceeds its cap must still allow a fitting
context-only body query to publish; an invalid surface keeps its body records
ineligible. Treat predictable admission misses separately from graph-capacity
failures so an over-cap `SourceInput` preflight does not clear unrelated query
nodes and retry the same miss. After an actual graph clear, preserve or recompute
each owner's dependency policy and reacquire handles in the new generation; the
old validated-hit marker cannot authorize publication across that generation
change. If publishing one owner's context itself fails its key, value, or edge
budget, retry the committed snapshot once after the clear with the same per-owner
policy. Clear and stop if the rebuilt working set still exceeds graph capacity.
A fallback for one owner to `SourceInput` is an optional optimization when the
failure is known to come from its context and the source dependency fits; leave
that owner unpublished when neither dependency fits. Add retained-session
controls for both a large declaration surface with small context-only bodies and
a context payload that exceeds its own cap.

The validated-body-hit marker now records whether the body requires `SourceInput`.
Publication validates its source result generation for ordinary bodies and checks
that the dependency list is empty for `complete_empty_body` and scanner-proven
zero-fact bodies; it also checks the exact body span, key, graph generation, and
result generation. Graph clears still invalidate the marker. Any future dependency
class must carry equivalent evidence for its exact current dependency set before
it can skip publication.

The existing `NameLookup` query returns only `(known, module_only)` and omits
binding types, signatures, attributes, and declaration identities. It can skip
name classification, but cannot alone authorize body-fact reuse. Body reuse needs
a distinct versioned canonical `FunctionFactName`/`CallTarget` projection or a
complete declaration-surface fallback; this projection is not a semantic-resolution
cache and need not serialize type details the fact walker does not observe. Do not
persist request-local declaration IDs or handles.

The query graph propagates dirtiness when a node's canonical result changes;
changing its input alone advances the node's input bytes but does not increment
its result generation or dirty its dependers (`ifq_query_commit`). Therefore a
`FunctionBodyFacts` edge to the current `NameLookup` result is insufficient even
if that lookup's input includes more resolver facts: the result can remain
`(known, module_only)` across a binding change, such as a const becoming mutable
or a same-name callable candidate being added. A body-context query must return
the exact typed facts the body walker consumes (or its canonical fingerprint),
so an observed dependency change changes the context result and reaches the body
through the reverse edge. Add a same-classification/different-binding
invalidation control before relying on this propagation.

If graph lookup, admission, evaluation, or result restoration misses, the collector
falls back to copying prior typed facts when the current declaration surface and
body exactly match; malformed or incompatible prior facts fall through to the AST
body scan. This preserves the existing safe reuse path when graph limits reject a
query. After a successful snapshot store, the private publisher seeds or updates
source and cacheable body nodes, which can repopulate a cleared graph; generation
exhaustion permanently disables graph use for that session. After collection,
publication rebuilds and reevaluates the source query. For body-query hits restored
successfully during collection, request-local markers let publication reacquire a
fresh body-query handle and skip duplicate body copying, hashing, and evaluation only
when graph generation, exact query key, body-record span, result generations, Green
dependencies, and graph health still match. The markers contain request-local IDs
and generation evidence, never query handles; graph clears and retries invalidate
them. The `body_query_publish_skips` counter exposes validated skips. Misses and
unrestored bodies keep the existing publication path. The resolver's `SourceInput`
admission also copies the declaration surface into a temporary span and again into
the encoded input before evaluation on each semantic request. A span-backed evaluator
could avoid those copies while keeping exact equality. These work-reduction paths are
not measured costs or speedup claims. No source-matched retained-edit benchmark has
qualified the graph path, and the implementation has not passed runtime parity or
performance qualification.
Persistent `semantic-session` and `compile-session` hosts keep graph evaluation and
publication disabled by default. Set `ELISA_STAGE1_INCREMENTAL_QUERY_GRAPH=1` to
opt in; the typed snapshot and exact-fact fallback remain active in either mode.
Per-value preflight guards are now present in the live source: the collector and
publisher check the exact encoded `SourceInput` size before making its graph value
copy, body lengths above 16 MiB skip graph copies, `ifq_query_evaluate` returns a miss
before hashing an oversized input, and direct-fact result size is validated against
the same per-value limit before serialization reserves or appends bytes. The typed
snapshot remains the fallback for values rejected by these checks. The collector
still assembles the proposed declaration surface needed for exact snapshot
comparison. These checks do not preflight remaining aggregate graph capacity: a
permitted body copy or canonical result can still be materialized before commit
discovers that the 16 MiB value pool or 32 MiB aggregate estimate has insufficient room. The aggregate logical
cap also excludes these pre-admission temporaries. A remaining-capacity preflight or
span-based evaluation path could reduce that transient peak; keep the graph opt-in.
These guards have source review only and still need parity and retained-session
performance evidence.
The opt-in `incremental-ga-cache` report now separates request-local
`function_body_facts_restored`, `prior_snapshot_fact_fallbacks`, and
`cold_body_scans` counts. They are mutually exclusive per collector candidate and
bounded by the candidate count. A restore means the graph result decoded and
validated against the trusted prior typed facts; a fallback means the graph path
did not restore and exact prior typed facts were copied; a cold scan counts a call
to `ifc_scan_candidate`, including candidates that the scan later rejects. The
`source_input_admitted` flag means both the exact SourceInput query hit and the
trusted prior declaration surface admitted the graph body path. It is false on an
exact-source session return because that path bypasses the graph, and it does not
describe either source-independent body-fact path that deliberately has no
SourceInput edge. The separate `zero_fact_body_eligible` and
`zero_fact_body_restored` counts describe scanner-proof/restore attempts before
final declaration-surface validation; if that projection fails, the collector
clears all cacheable body records and publication does not proceed. The
`zero_fact_body_publish_skips` and `zero_fact_body_commits` counts apply only to
successfully published graph records. These class counters supplement, rather
than replace, the general restore/fallback/scan counters.
These counters describe routing only; do not claim a production query engine or
speedup until parity controls and measured results show the graph improves the
retained-edit path.
