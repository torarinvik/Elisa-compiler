# Typestate cleanup: implementation and release gates

This work is shared with Stage0's `codex/wasmbrowser-typestate` branch. Both
worktrees were fast-forwarded from `origin/main` before implementation. This
document distinguishes the target design from capabilities actually verified.

## Target model

`T[State]` has one surface spelling and two distinct sources of authority:

- **Protocol states:** construction and legal, implemented transitions establish
  the state. No field predicate and no synthetic mutable discriminator is needed.
- **Derived states:** pure predicates establish the state from values. A type
  annotation cannot contradict the fields; mutation must re-establish the
  predicate or invalidate the refinement.

Initially these modes must be exclusive for a state family. A transition graph
authorizes a state edge, independently of function names; it is not an implementation of resource acquisition,
release, publication, or any other effect. The legacy generated tag-writing
functions must not become the authority for the new protocol mode.

State identity must include the resolved owning declaration and module. Matching
only a string such as `Open` is not sufficient. Ownership, borrowing, nullability,
and protocol state remain independent facts.

## Delivered foundation

- Contextual constructors cannot contradict their destination's derived state.
  Stage0 already enforced this; Stage1 now has the corresponding check.
- Named derived-state construction, return values, and readonly borrows lower to
  the ordinary struct representation. Backend erasure requires an exact existing
  `(owner, state)` predicate; it does not erase arbitrary unknown brackets.
- `for` exit facts include the zero-iteration path, as `while` exit facts already
  did. A body transition cannot unconditionally establish the exit state.
- Match arms start from the same incoming facts, not the preceding arm's state.
  Their exit facts retain a singleton only when all arm results agree.

These are targeted fixes, not a claim of complete typestate soundness. In
particular Stage1's current flow abstraction is still singleton-or-diverged, not
a general state-set analysis over resolved places and aliases.

## Implementation sequence

### 1. Explicit state-family metadata

Introduce resolved state-family IDs, protocol/derived mode, declared states,
construction authority, function-independent transition edges, and terminal states in
both compilers. Replace protocol sentinel annotations with structured metadata;
retain a compatibility adapter for legacy syntax until its users migrate.

Required negative controls: duplicate states/edges, unknown endpoints,
foreign-family states with the same spelling, ambiguous module lookup, and
mixing protocol authority with derived predicates.

### 2. Classic construction and consuming transitions

Support predicate-free state families with a function-independent graph:

```elisa
affine struct File[state Closed | Open]:
    handle: i64
    transitions:
        Closed -> Open
        Open -> Closed
```

Stage0 now implements this first subset. The first declared state is the initial
construction state. Construction and `transition[Open](move file)` are restricted
to the existing owning-module privacy domain (including child modules). Root-level
declarations share a namespace; libraries requiring encapsulation must use a module.
No functions are synthesized or named by the graph. Preservation needs no self-edge.
Any independently implemented function within the authority domain can use an edge.
Consuming transitions require linear/affine ownership and an explicitly moved local
or parameter. A copied plain struct may declare a graph but cannot use the intrinsic.
The payload is transferred unchanged; external effects remain separate obligations.

Stage0 rejects target-state construction, direct and nested inline `zeroed`, missing
edges, missing moves, unknown targets, old-owner reuse, and post-move borrowed aliases
in targeted tests. LLVM lowering checks identical payload field types before
reconstructing the destination aggregate; unsupported representations fail closed.
Stage1 still rejects predicate-free named families. This is not a parity release;
Stage1 must acquire equivalent structured metadata and enforcement before enabling it.
Broader alias, control-flow, cross-module, and generic negative controls remain gates.

The descendant-module controls exposed a Stage0 identity bug: parsed named-state
generic parameters retained the leaf `StateOwner` while a consuming transition
constructed a qualified family name. A legal descendant transition therefore
reported identical printed return types as incompatible. Semantic struct creation
now qualifies its copied state-parameter metadata, and field analysis uses that
semantic copy; the source AST remains unchanged. Go regressions establish distinct
state types/canonical type IDs for equal spellings in separate modules, all-source
union checks, borrowed alias rejection, descendant authority and ordinary user
functions named `transition`. The descendant construction/transition/payload
round trip also executes at O0/O2 under the Stage0 gate.

`protocol_family_identity.elisa` separately formalizes a resolved family/state
key: four separation/reflexivity laws plus the key predicate replay 10/10
obligations; the claim that one state ordinal merges separate families rejects.
These are model laws conditional on canonical family IDs, not proof of Go's
qualification algorithm. Compiler regressions provide that source-level evidence.

Stage1's parser now preserves structured `StateFamily` and `StateTransitionEdge`
rows in `Ast::File`, keyed by owning module, declaration name, and declaration
position. Edges retain the owning declaration's byte offset as well as its line;
line numbers alone are not canonical identity. The semantic loop-view copy preserves both tables. Its transition block
parser creates no operation declarations. An executable self-hosted parser probe
checks state order, affinity, both edges, unchanged declaration count, metadata
preservation, and two same-named families in distinct modules. This is parser
infrastructure only: the missing-derive guard and unsupported-intrinsic errors
remain until Stage1 ownership, construction authority, graph checks, provenance,
and backend lowering are implemented together.

Stage1 now also has a structured graph-validation pass, invoked on the semantic
loop view. It checks nonempty families, duplicate states, unknown edge endpoints,
duplicate edges, derived/protocol mixing, and edges without a named family. The
paired graph-validation gate requires the intended diagnostic and semantic exit
status; the old missing-derive rejection alone does not count as validation.

Symbol collection now resolves state-family metadata to existing `DeclId` rows,
requiring a unique struct with matching module, name, line, and byte offset.
Resolved edges carry that same declaration ID and their immutable source-row
index. Detached metadata without its declaration produces an explicit error and
no resolved family/edge authority. The metadata executable checks distinct IDs
for two same-spelled module families, edge-to-family IDs, and the detached control.
This is declaration resolution, not state-qualified alias lookup or ownership.

The resolver now records `BindingDeclaredType` rows for function parameters and
annotated locals: lexical `BindingId`, declared structural `type_id`, complete
annotation AST, module, and source position. Keeping the original annotation
preserves state arguments, `lmut`, and qualified alias spellings even when
structural interning erases qualifiers. The probe checks those retained forms;
they are not themselves resolved state identities or transition authority.
The initializer is resolved before the new local binds, and
branch-scope reference resolution retains existing distinct binding IDs. A
self-hosted probe checks inner shadowing, restoration of the outer owner, same
spelling in a second function, and distinct state-qualified/ref type shapes.
Each row also retains explicit borrow access, writable-borrow access, `lmut`, and
binding mutability independently of the structural type ID. Capability inspection
peels only outer wrappers: references inside container element types do not make
the container itself borrowed. The probe checks readonly/writable references,
`lmut` versus an owned value with the same erased type ID, a mutable owned value,
and a container of references. These are declared syntax facts, not yet ownership
authority: inferred bindings and nominal alias capabilities remain required
before consuming transitions use them.

Symbol collection also preserves complete `TypeAliasDeclaration` targets under
canonical `DeclId`, owning module, and source position. The older bare-target
tooling columns remain unchanged. The binding probe checks reference and `lmut`
state-qualified targets in same-spelled aliases from different modules and an
alias-to-alias target. This prevents irreversible capability/state information
loss. The binding capability channel now follows lexical and qualified
alias chains in the alias declaration's module and retains the terminal nominal
`DeclId`. References and `lmut` remain borrowed through the chain. Cycles,
equal-rank ambiguity, missing targets, depth exhaustion, selective-import lookup,
and generic-alias applications return `known: false`, never owned authority.
The executable probe checks separate module families, qualified uses, a cycle,
and duplicate same-scope aliases. Qualified lookup also searches enclosing module
ancestors, preferring the nearest matching module/member and enforcing separator
boundaries. It reuses the existing module-path matchers rather than allocating a
joined qualifier. Controls distinguish root, parent, and inner sibling aliases
and an `OuterKit` prefix collision. Qualified module aliases now select the nearest
lexically visible `using ... as ...` declaration. Target metadata must agree on
scope, line, and byte offset; duplicate aliases or targets remain unknown. Target
modules resolve relative to the import's declaration scope before absolute root
fallback, and remaining path segments stay under that selected module. Executable
controls cover inherited imports, local overrides, separate sibling imports,
unrelated and prefix-colliding modules, duplicate aliases, nested paths, and
relative target precedence. Selective `using Module::Type` and `from Module import
Type` records now preserve lexical scope and individual token offsets. Capability
lookup pairs member/source records by scope, line, and offset, resolves the source
module in the import's scope. Non-root lexical declarations take precedence;
visible imports form a combined lookup tier before root fallback. Conflicts,
duplicate target declarations, and missing source metadata remain
unknown; repeated imports of the same declaration do not invent ambiguity.
Controls cover multiple members and sources on one line, inherited imports,
nearer local declarations, sibling isolation, conflicting sources, and relative
module precedence. A sparse import-only table prevents per-binding scans of the
complete fields/effects/generics annotation stream. Wildcard imports now use an
explicit scoped marker, distinct from module aliases. Resolved wildcard modules
without the requested member contribute nothing. Controls cover multiple wildcard
sources, inherited imports and conflicts, sibling/prefix isolation, lexical
precedence, repeated imports, and the absence of unqualified leakage from aliases.
Chained module-alias targets and generic substitution still need implementation; this
channel does not yet authorize moves. Older file-wide import lists are deliberately
not ownership evidence.

Each declared binding now also carries `BindingStateIdentity`: a canonical family
`DeclId`, state ordinal in that family's declaration, and protocol/derived mode.
The full semantic-check and reference-resolution paths populate resolved family
metadata before binding resolution, not only declaration-only symbol collection.
Single named-state applications resolve through qualified/imported type heads and
non-generic alias chains in each alias's declaration scope. Explicit reference and
`lmut` wrappers preserve state identity without changing their borrow capabilities.
Unknown states, duplicate occurrences of the queried state, cycles, unqualified
bare families, unrelated containers, and unsupported generic/union applications
remain unknown. These records identify annotations; they do not certify graph
validity, establish runtime state, or authorize consuming transitions. Executable
controls distinguish state ordinals, same-spelled families across modules, imported
aliases, qualified construction types, outer borrow wrappers, and negative cases.
Files with no resolved state families return unknown immediately, avoiding a second
nominal/import traversal of every ordinary binding in self-hosted compiler builds.

Explicit move operands now have `ResolvedBindingMove` source records produced by
the lexical resolver. Whole-local identifiers, including parenthesized identifiers,
retain their resolved `BindingId`, move span, and operand span. Shadowed names and
same-spelled parameters in different functions cannot collapse to one owner.
Projections, complex expressions, unresolved names, and depth exhaustion retain an
unresolved record with no binding authority rather than guessing a root. Borrowed
parameters can have resolved move records without becoming legal consuming inputs.
These records are source occurrences, not an execution trace: branch/loop joins,
implicit consumption, partial places, borrow invalidation, and legal-move decisions
still require ownership flow analysis. The existing name-based affine checker is
not replaced or weakened by this metadata channel.

`ownership_flow_domain.elisa` defines the Boolean components for possibility-set
joins (OR), knownness joins (AND), and the liveness portion of move eligibility
(`known and may_live and not may_consumed`). Its complete truth tables execute
inside the binding regression. Borrow exclusivity, affinity, matching BindingIds,
state legality, and reachability are separate caller obligations; this module is
not yet integrated into a control-flow ownership checker or transition admission.

`test/proofs/ownership_flow_domain.elisa` imports that exact implementation rather
than a copied model. The Boolean-domain proof is now **admitted: 32/32 obligations**,
with 32/32 independently replayed certificates, zero semantic errors, and no trusted
assumptions. All three implementation bodies and thirteen client laws verify,
including associativity, commutativity, idempotence, identity, and consumed/unknown
input denial. Seven false claims reject at their postconditions. The admission gate
checks repeated reports, source/product hashes, all function-summary statuses and
complete replay. This admission applies only to this Boolean domain, not binding
resolution, ownership flow, borrow invalidation or transition code generation.

Coverage progressed through 19, 24 and 25 obligations before bounded same-operator
join normalization and void-return summary rewriting closed the remaining seven.
The original postconditions remain unchanged; proof bodies explicitly evaluate
the pure calls needed for their verified summary facts. Search and kernel replay
independently compare flattened witnessed atom sets, rejecting mixed operators,
numeric literal leaves, missing witnesses and fuel exhaustion. Formation precedes
constant absorption, so malformed operands cannot be erased by a neighboring
constant. No proof-analysis budget was increased or foreign axiom added.

This probe exposed a separate self-hosting diagnostic defect: raw-reference
classification consulted an outer structural type row through an intentionally
unknown loop/pattern binder. It now honors the scoped-binder sentinel, matching
the inference walker. Paired controls accept the inner `sview` loop item and still
reject the restored outer `u8&` as a string argument after the loop. This is a
scope-classification fix, not proof of complete loop-element ownership typing.

The remaining transition implementation must track values by existing lexical
`BindingId` and resolve qualified/imported type uses and aliases to the family
declaration ID. Do not extend
the legacy function-name/sentinel protocol checker: its bare-name tracking is not
adequate for shadowing, independent operation names, or module-separated families.
State-qualified types need structural type identity through calls, returns,
containers, and references, followed by owner consumption and borrow/provenance
transfer. Constructor authority, nested zero initialization, record updates,
casts, and reference projections need negative controls before relaxing the guard.

Start with owned, consuming transitions. Accept the declared source state only;
consume the old value; establish the target on every successful exit. Reject
arbitrary target-state literals, annotation laundering, unauthorized transition
authority, old-value reuse, surviving aliases, and graph edges without checked
implementations. State declaration must not permit forging native resources.

### 3. Place-based control flow and exclusive borrows

Use scope-resolved places rather than bare local names. Track possible states
through branch joins, loop fixed points, nested expressions, match bindings,
shadowing, early return, break, continue, and exception paths. A call requires
validity for every possible incoming state unless an explicit narrowing occurs.

For borrowed transitions, require exclusive mutation and invalidate every alias
whose view would otherwise retain the old state. Opaque calls invalidate state
facts unless an explicit trusted boundary contract restores them. Contracts
must be checked against callee bodies, not merely propagated to callers.

### 4. Derived-state hardening

Check contextual construction in returns, arguments, nested fields, and record
updates, not only local declarations. Ensure predicates are pure and well-defined;
check coverage/overlap according to the specified state-set semantics. Unknown
field mutation or opaque effects must not silently preserve a singleton.

Do not interpret an unknown predicate as true. Do not give protocol transitions
authority to override derived-state predicates.

Stage0 record updates previously kept the input's derived state even when a
replacement field made its predicate false. They now classify one simultaneous
replacement map, preserving the input state only when every predicate is
unaffected. Unsupported dependency expressions and exhausted traversal limits
count as possibly changed. Unchanged fields are not re-read from the input AST
after argument analysis, because those reads could observe a later mutation
rather than the captured payload. Unknown replacements widen instead of keeping
a stale singleton. A one-state family's full set is also a singleton, so unknown
or incomplete predicate evidence now diagnoses instead of being accepted as proof
in both construction and changed record updates. Known predicate gaps/overlaps
also diagnose. Constant replacements can establish a different derived state;
unrelated-field changes preserve the existing state.

LLVM record-update lowering now uses the checked result type. It shares a
same-family payload reconstruction helper with classic consuming transitions:
direct aggregate kind, packedness, field count and exact LLVM field types must
match. No state tag or unchecked reinterpretation is added. The native Stage0
gate checks layout and copy preservation while changing Alive/Dead states at
O0/O2; invalid preserved-state and unknown-singleton cases reject without an
artifact. Full Stage0 semantic and backend suites pass.

`derived_update_policy.elisa` formalizes preservation/narrowing conditions:
16/16 obligations independently replay; opposite changed/unknown-singleton claims
reject. These are decision-policy model laws, not a proof of the Go dependency
walker, evaluator or LLVM emitter. Preserving predicates that depend on both
changed and captured unchanged fields still needs a stable symbolic snapshot and
proof-aware inference; this implementation conservatively widens those cases.
**Stage1 enforcement remains incomplete:** contextual result checks now reject
both `derived_record_update_forged.neg.elisa` and
`derived_record_update_single_unknown.neg.elisa` instead of emitting LLVM.
Predicate-changing updates with unknown result evidence and unknown contextual
construction receive a specific unproven-evidence diagnostic. A bounded structural
dependency walk distinguishes unrelated-field changes: both operands must have
known dependencies; changed fields combine by union. Foreign/unsupported terms
and exhausted limits are possibly changed, not proof of preservation. Native
singleton controls accept proven replacements and unrelated-field updates at
O0/O2 while preserving the input copy.

The preservation-only contextual-result gap is now closed by
`check_derived_source_frontier.elisa`. Facts are keyed by exact BindingId and
canonical family ID. Parameter annotations seed entry facts only; local
annotations never assert the initializer's current state. Proven canonical
construction and bounded literal field writes establish snapshots. Every
possible source state must equal the requested canonical result state before an
unrelated-field update can preserve it. Unknown evidence grants no permission.
The previous name-based derived call checker is not reused as this authority.

`derived_source_state_smoke.sh` now passes, rather than being deliberately red.
Both compilers reject wrong-state relabelling, a mixed Alive/Dead branch union,
unknown field writes, and cross-family updates despite identical owner/state
spellings, with semantic exit 1 and no artifact. Four positive programs execute
in Stage1 at O0/O2: ordinary and conditional preservation, a literal write before
copying, two reachable writes establishing Dead, and an early-return predecessor
that must not poison the continuing state. These preserve the caller's input
copy. Comparing against the original Alive annotation would still be an invalid
substitute for current facts.

Snapshot/state storage uses retained flat pools (8192 entries each); facts carry
validated offsets, not temporary nested arrays. Snapshot evaluation has depth
128/fuel 8192 bounds; reclassification currently supports up to 256 named states.
Invalid ranges, unsupported values and exhausted storage become unknown, not
partial permission. Branch joins use the admitted reachable-knownness law and
union states across every reachable predecessor; lexical exits discard only
their own binding IDs. Captured field values are dropped at joins until an exact
equality certificate is available. Calls, borrowed/uncertain writes, unverified
operators and uncertified constructors invalidate evidence conservatively.
Match guards are included in effect coverage, including effects before a failed
guard. Statement traversal has shared fuel/depth bounds and reports exhaustion.

Stage1 now computes bounded state-set fixed points for `while` and builtin
integral range `for` loops: head = entry union reachable back edge. Equality
compares canonical IDs and semantic state sets, not pool offsets or insertion
order. Captured values are dropped at joins. Speculation suppresses frontier
diagnostics; the body is checked once against the stable head, so a first-iteration
success cannot hide an invalid later iteration. Pool offsets are relocated into
the retained destination on copies. Failure to converge within 64 transfers,
shared fuel/depth exhaustion, and unsupported control flow retain explicit
unknown coverage rather than partial permissions.

Known-false `while` conditions and known-empty literal ranges preserve entry
facts. Proven nonempty ranges execute a first transfer before joining possible
remaining iterations; singleton ranges execute exactly once. Numeric range bounds
must be literal or resolved integral bindings, not custom iteration calls.
Captured statement loops are traversed through the semantic `Block("loop")`
wrapper, including header declarations and lexical exits. By-value primitive
counter writes preserve unrelated self-field facts only after canonical binding
and non-borrowed capability checks; scalar references may alias predicate fields
and invalidate instead. Break/continue, custom iterators, stateful element binders
and uncertified jump paths still require more CFG/effect coverage. Literal-true
non-fallthrough is inferred only with complete body coverage.

`derived_source_loop_stage1_smoke.sh` passes at O0/O2, covering finite counter
loops, unknown-count preservation, known-empty/false loops, nonempty state changes,
and singleton ranges with input-copy preservation. Zero-iteration narrowing,
later-iteration copies with stale state, break-before-write and scalar-reference
alias counterclaims reject semantically without artifacts. The existing source,
result-context, coupled-predicate and typestate-foundation gates also pass.

**Stage0 loop transfer now passes the focused native corpus.** Literal-false `while` and constant-empty
ascending default-step ranges now preserve the entry tracked typestate while
still checking the body. Explicit `break`/`continue` snapshots now carry current
tracked value types as well as affine state in while, range-for and iterable-for
loops; a body that exits through a jump can no longer discard a state-changing
write. Focused controls reject six direct mutation/jump combinations and two
mixed branch/jump paths with the actual return-type mismatch, while unchanged
and unreachable jump controls accept. A separate bounded, binding-keyed transfer
now stabilizes while/range loop heads without replaying borrow/effect analysis,
optimization recording or SMT hypotheses. It checks the stabilized body, retains
zero-iteration predecessors for unknown counts, transfers proven-nonempty ranges
at least once, and excludes break edges from the back edge. First-iteration
variable facts cannot classify a range or justify literal reclassification.
Fixed-width integer range arithmetic uses mathematical evaluation with a
representation check at every node, including u64's high half and overflowing
inclusive ends; unknown/target-dependent representations stay conservative.
Fuel (8192), depth (128) and iteration (64) exhaustion and unsupported coverage
reject and do not install partial narrow facts. Clone memos are shared across
bindings within a frontier. Existing checked call poststates are replayed through
the pure type transform; other effects and possible scalar-reference aliases
widen. Generated constant-true capture wrappers no longer add impossible skip
paths to specialized-type/function-value/range joins.

`derived_source_loop_stage0_smoke.sh` executes the shared positive program at
O0/O2 through Stage0's C archive/link path and requires semantic exit 1 with no
artifact for zero-entry, stale later-iteration and break-before-write controls.
`derived_source_loop_stage0_audit.sh` is now green and requires the current-state
diagnostic, not an unrelated failure. These focused controls are not full loop,
diagnostic, ownership or compiler parity.

**Predicate knowledge remains a critical Stage0 gap.** The new
`derived_source_single_state_unknown.neg.elisa` counterexample currently emits
LLVM in Stage0 while fresh Stage1 rejects unknown predicate evidence. A single
case's full possible-state set is not a knowledge certificate. The separately
named `derived_source_single_state_stage0_audit.sh` is deliberately red. Next
priority is explicit knowledge in the Stage0 frontier and source/exit contexts,
including symbolic updates, unknown effects and one-case/non-exhaustive families;
do not hide this by treating a full state set as known or enabling classic Stage1
transitions. Pure-root derived families are covered by this transfer; top-level
iterable loops, nested-only state-bearing roots, pattern/guard refinements,
general effect summaries and full predicate coverage/overlap still need work.

**Remaining enforcement/inference work:** match joins retain the entry path until
exhaustiveness is certified. Checked call/effect/alias summaries, pattern/loop binder seeding,
whole-binding reassignment and copy transfer, exact captured-value joins, general
argument/assignment contexts, symbolic predicates, state-union annotation
resolution and predicate coverage/overlap remain unfinished. Some valid programs
therefore reject conservatively. This incremental return/local preservation
check does not replace the legacy name-based call/balance checks or establish
complete typestate support. Predicate-free Stage1 families remain disabled.

`derived_source_join.elisa` is admitted with all 22 obligations independently
replayed, deterministic repeated reports and no trust/replay gaps. It imports
the actual reachable-knownness/possible-state Boolean domain used by this pass;
dead-source knowledge and dropped-live-state counterclaims reject. These are
domain laws, not a kernel proof of the AST walker, pool management or resolver.

`derived_source_loop_head.elisa` is admitted with all 26 obligations independently
replayed, deterministic reports and no trust/replay gaps. Its entry/back-edge
membership, reachable knownness and idempotence laws import the actual Boolean
domain used by the compiler. Dropped zero-iteration entries, unknown back edges
hidden by known entries, and discarded later states are rejected counterclaims.
These do not prove the AST fixed-point algorithm or range/alias classifier.

`derived_source_loop_exit.elisa` adds 24 independently replayed obligations for
entry/body/jump membership and knowledge joins; dropping a reachable break state
or hiding an unknown continue state are rejected counterclaims. The admission
gate checks deterministic full reports, zero semantic errors, no trusted
assumptions, complete certificate replay and unchanged input hashes. These laws
model exit edges and do not prove the Go jump snapshot/traversal implementation.

`derived_source_for_entry.elisa` adds 24 replayed obligations for zero-entry
admission, known-nonempty exclusion, singleton transfer and retained break states.
Opposite zero-entry claims reject. These laws do not prove the range arithmetic
recognizer, first-iteration transfer, or the new Go fixed-point implementation.
The proof assistant now admits validated opposite-connective subtrees as opaque
signed islands and reduces their constant identities. Matching preserves exact
subtree/polarity identity without distribution, arithmetic evaluation, synthetic
premises or arena rewriting. Eight dedicated obligations and 61 raw-kernel
controls pass; wrong connective/polarity, missing witnesses, malformed/cyclic
islands and exhausted bounds remain rejected.

`derived_source_snapshot.elisa` is now admitted with all 20 obligations
independently replayed, deterministic repeated reports, zero semantic errors,
zero replay gaps and no trusted assumptions. Annotation-as-current-evidence and
unchanged-field relabelling counterclaims reject. Producer and kernel now accept
primitive comparisons as opaque Boolean atoms only with stable witnessed
identifier/scope/literal operands and no overriding untrusted-operator marker.
They preserve exact operands, operator and negation polarity; they do not
evaluate arithmetic or complement ordering operators. Calls, fields, arithmetic
operands, malformed arena nodes and missing witnesses remain excluded from this
normalization. Six dedicated positive obligations and 55 raw kernel controls
pass. **This proves the policy model, not the AST algorithm:** the native gates
now cover the preservation gap, but general current-state inference and loop,
effect and symbolic coverage remain incomplete.

`derived_dependency_join.elisa` is now admitted: bounded signed-atom normalization
in the proof producer and independent kernel proves the non-constant De Morgan
equivalence without distribution, arena rewriting or synthetic premises. All
26 obligations replay (16 imported policy obligations plus 10 join obligations);
one-known/one-unchanged counterclaims reject. Complete primitive-tree validation,
atom witnesses, fuel/depth/atom bounds and polarity are retained. These policy
model laws are not a proof of the dependency AST walker or source-state validity.

Returns and annotated locals resolve their expected canonical derived family and
state (including alias-carried states). Direct record updates and constructors,
parenthesized results and conditional result branches are checked against that
destination. Return contexts are retained through blocks, loops, branches and
match arms. A predicate decided false from supplied replacement fields refutes
the promised result; missing captured fields are unknown and never re-read from
the mutable input. This is refutation, not permission to narrow on unknown
evidence. Inferred locals, assignments, argument contexts, result unions,
coverage/overlap and proof-aware unknown-state handling remain required work.

`derived_result_context_smoke.sh` executes valid Alive/Dead changes and coupled
two-field updates (both field orders), alias/conditional returns, unrelated-field
preservation and input-copy preservation at O0/O2. Seven negative fixtures reject
with semantic status 1 and no artifact: direct, local, alias, bare-constructor,
conditional, match-arm and coupled-field result contradictions. The
`derived_result_refutation.elisa` policy model adds 12 independently replayed
obligations and rejects unknown-as-contradiction and true-as-contradiction claims.
These model laws do not prove contextual traversal or state-set inference.

Stage1's predicate evaluator now reads one explicit field snapshot and supports
comparisons with fields on either side, checked addition/subtraction/multiplication,
parentheses, Boolean conjunction/disjunction and negation. Only `self.field`
selects snapshot fields; foreign receivers do not. Missing or duplicate fields,
unsupported operators, overflow, depth 128 and exhausted shared work fuel 8192
produce unknown evidence. Field-initializer arithmetic cannot recursively read
the new snapshot. Both Boolean operands must be understood: a constant branch
does not erase an unsupported atom. Field ordering does not alter classification.
This enables coupled-field constructor checks, but is not itself record-update
admission, coverage/overlap enforcement or proof-aware symbolic inference.

`derived_coupled_constructor_smoke.sh` executes paired coupled-field Boolean
predicates at O0/O2 and rejects a contradictory constructor without an artifact.
`derived_snapshot_predicate_probe.elisa` exercises the actual evaluator's known
and unknown results, duplicate/missing/foreign fields, overflow, unsupported
division, ordering and budgets. `derived_snapshot_knowledge.elisa` contributes
12 independently replayed knowledge-policy model obligations, with unknown-atom
and exhausted-budget counterclaims rejected; it does not prove the AST evaluator
or checked arithmetic implementation.

Stage1 now preserves each derived rule's declaring module and exact struct source
position, and resolves it to the canonical family declaration ID. Resolution
requires exactly one matching derived family; detached, ambiguous or mismatched
rules retain an unresolved sentinel rather than falling back to a bare name.
`derived_rule_identity_probe.elisa` exercises root and nested same-named families,
opposite predicates, missing declarations, incorrect source positions and module
substitution. This is identity infrastructure, not predicate enforcement: the
constructor checker now resolves the explicit state-qualified type in its owning
module and selects only rules with the same canonical family ID and state. The
paired `derived_constructor_family_smoke.sh` gate accepts two same-named families
with opposite predicates and rejects a contradictory literal in its own family.
The flow checker and record-update checks still need canonical enforcement before
the demonstrated record-update holes can be closed safely. Alias-carried states,
broader contextual construction and unknown predicates also remain open.
Stage1 qualified nominal bracket applications now use canonical lookup rather
than treating the state argument as a value identifier. The lookup helper takes
a read-only table; shadowed heads, dotted paths and unresolved/ambiguous nominal
paths do not suppress value-index resolution. The previous valid
`Owner::File[Valid]{...}` undefined-state reproducer now emits LLVM and executes
at O0/O2. `qualified_typestate_constructor_smoke.sh` also rejects contradictory
qualified construction and checks that missing/shadowed paths and local array
indexing still diagnose missing value identifiers. Unknown identifier state
arguments on canonical named-family constructors receive a specific semantic
diagnostic, rather than relying on a backend decline. This does not yet provide
qualified generic-function specialization or unknown-predicate enforcement.

`derived_rule_selection.elisa` supplies 12 independently replayed selection-policy
obligations, including unknown-family, protocol-family, different-family and
different-state exclusion. Opposite same-spelling/unresolved-authority claims
reject. These model laws assume canonical resolution and do not prove the parser,
constructor traversal or predicate evaluator.

`qualified_type_application.elisa` adds 10 independently replayed guard-policy
obligations with shadowed/missing-path counterclaims rejected. These are model
laws, not a proof of nominal lookup, scope traversal or LLVM lowering.

### 5. Fallible operations and terminal obligations

Each outcome needs a checked state contract: success, failure, early return, and
cleanup. Verify terminal obligations on all exits. Test zero iterations, repeated
iterations, partial transition failure, and resource escape through aggregates.

### 6. Deprecate positional aggregate-slot syntax

Inventory `T[&]`, `T[!]`, and `T[?]` uses. Specify explicit nullability/refinement
replacements, preserve their guarantees, add compatibility diagnostics, migrate
libraries and compiler sources, then remove the syntax. These markers are not
protocol states and must not be mechanically converted into named states.

### 7. Proofs and WasmBrowser dogfooding

Prove the state-set join/transfer properties, construction non-forgeability,
transition preservation, and alias invalidation alongside implementation. The
proof assistant's missing features are implementation work, not a reason to admit
an unproved claim. Tests and compiler acceptance are not kernel proofs.

Start WasmBrowser migration with cache/catalog transactions and native-resource
lifecycle boundaries. Preserve existing value, FFI, and runtime gates; add
negative compile tests and runtime controls for each migrated lifecycle. A
protocol-state proof alone does not prove filesystem durability or OS behavior.

## Current regression gates

- Stage0: `go test ./src/parser ./src/semantic -count=1` from `compiler/`.
- `test/parity/protocol_graph_stage0_smoke.sh`: Stage0-only graph round trip,
  independent operation names, tag-free layout, and execution at O0/O2.
- `test/parity/protocol_graph_metadata_smoke.sh`: self-hosted Stage1 metadata
  execution and retained semantic rejection; not a transition-acceptance gate.
- `test/parity/protocol_graph_validation_smoke.sh`: paired declaration-level
  graph rejection controls, independent of the unsupported-transition guard.
- `test/parity/typestate_binding_identity_smoke.sh`: lexical binding/type-record
  controls; not a state-transition or full ownership-soundness gate.
- `test/parity/binding_loop_string_shadow_smoke.sh`: paired raw-reference/string
  boundary controls across loop shadowing and restoration.
- Stage1: a fresh seed from this Stage0 worktree, never a stale product bypass.
- `test/parity/typestate_foundation_smoke.sh`: paired semantic positives and
  negatives, complete LLVM emission, and named-state executables at O0/O2.
- `test/parity/linear_typestate_codegen_smoke.sh`: existing legacy behavior.
- `test/parity/generic_builtin_state_identity_smoke.sh`: distinct builtin state
  identities and rejection of runtime storage of phantom state tokens.
- `test/parity/protocol_state_boundaries_smoke.sh`: protocol states checked at
  every argument, declaration, assignment and return, read-only borrows that keep
  the state, values given away without `move`, linear values that must be used
  up, and transitions after reads, with Stage0's messages on both compilers. A
  value given to a local, an assignment or a return needs `move` wherever it
  names a linear local: directly, in parentheses, in a branch of a conditional
  expression or as a value block's tail, also when the block declares that local
  itself. A `match` or a conditional expression uses a linear value up only when every arm
  or branch it can run does: a `match` that names every variant or ends in `_`,
  but not one over integers with no `_`, which may run no arm at all. An `if`
  whose branches each use the value up and return uses it up too; nothing after
  it runs.

The broader `diagnostics_diff.sh` gate is **not green**: the final 2026-10-03 run
reported 104 missing/changed Stage0 messages. The constructor-mismatch wording
now agrees. Three new legacy-flow negative controls still receive Stage1's
state-focused message rather than Stage0's complete argument-type wording.
Other failures include ownership and lifetime diagnostics. No baseline comparison
has established attribution for the whole corpus; do not label all remaining
failures pre-existing or claim full diagnostic parity from the focused passes.

New features require paired accepted/rejected programs and executable checks
where layout or lowering changes. A timeout or backend decline does not count
as a successful semantic rejection. Deprecation and dogfooding remain gated on
the guarantees above; neither is completed by the current foundation patch.
# Reachability-aware ownership joins

The Boolean domain now provides `join_reachable_possible` and
`join_reachable_known`. Dead predecessors contribute neither possible ownership
nor missing knowledge; two dead predecessors produce unknown/no possible owner.
Callers must still establish matching BindingIds and actual CFG reachability.
These helpers are not yet an ownership walker or transition admission.

`test/repro/ownership_reachable_join_probe.elisa` exhaustively checks all sixteen
Boolean input combinations against a branch-based reference calculation.
`test/proofs/check_ownership_flow.py` now requires 36/36 independently replayed
domain obligations and a separate 16/16 reachability report (shared imported
helper obligations overlap), with the seven existing false claims rejected.
The earlier 32/32 figures below describe the preceding admission milestone.

## BindingId-indexed fact operations

`binding_identity_types.elisa` now holds the single canonical DeclId/BindingId
definitions and `OwnershipBindingFact`; the semantic facade and standalone
native controls import those same types, not a test substitute.
`ownership_binding_flow.elisa` joins only matching IDs, fails closed on invalid
declaration IDs and cross-binding joins, excludes unreachable predecessor facts,
and consumes a live known owner once. Failed consumption leaves facts unchanged.
Serial zero remains valid, matching the actual resolver allocator. The two
Boolean identity helpers expose their actual field predicates as postconditions.

`test/parity/ownership_binding_flow_stage0_smoke.sh` checks actual fact operations
at O0/O2: shadow/function isolation, consumed/live branch join, dead branch
exclusion, all-dead joins, repeated consumption, and all sixteen consume inputs.
It also compares all 256 pairs of frontier facts against an independent
branch-based calculation. The fresh Stage1 product executes this probe too.
These record operations now have an initial observational AST control-flow
integration (see below); they do not authorize consuming transitions.
They do not establish borrow invalidation, affine type eligibility, state edges,
or legal native effects, and do not enable Stage1 consuming transitions.

`ownership_binding_identity.elisa` dogfoods the actual identity helpers and now
passes 21/21 obligations with 21/21 independent replay. The earlier 20/21 gap
was a missing constructor case in replay's exact-expression comparator, not a
false law or a required extra assumption. Replay now checks nominal type,
field order/names/count and nested initializers exactly. The source law was not
weakened. `check_ownership_binding_identity.py` is an admission gate with repeated
reports, freshness/source hashes, zero replay gaps, and three false identity
claims rejected. `ownership_identity_replay_probe.elisa` also checks the scalar
comparison/summary control (6/6 replay), isolating the former record-specific
failure. This establishes identity laws, not the control-flow ownership walker.

## Exact occurrence lookup for the ownership walker

`ownership_binding_at_position` resolves an occurrence by enclosing declaration
ID and exact byte span. Ordinary tables use the existing owner-linked reference
index, so a lookup visits that function's references rather than the whole file.
An explicitly invalidated index uses the canonical scan. Line-only positions,
misaligned arrays, conflicting BindingIds at a span, malformed links, and index
cycles return unknown; the walker must never turn unknown into move permission.
Repeated rows may agree only on the identical BindingId. No spelling fallback
is provided. The binding identity native probe compares indexed/fallback lookup
and includes ambiguous/misaligned/cyclic controls (87–92).

The identity admission suite has expanded from 21/21 to 23/23 replay with the
missing-declaration-is-invalid law. `ownership_binding_separation.elisa` now also
passes 23/23 producer obligations and independent replay, including arbitrary
distinct serials/functions and the renamed-parameter counterpart. These reports
share imported helper obligations and must not be summed as distinct theorems.
The admission checker requires five false identity claims to reject.

Closing the separation laws required two proof-assistant fixes: bounded truth
transport from exact witnessed comparison premises through logical connectives,
and simultaneous substitution that does not re-substitute caller names inside
an already-inserted constructor/record-update argument. Whole-expression
formation checks run before Boolean absorption. Native controls reject wrong
polarity, missing premises/witnesses, malformed siblings and exhausted fuel;
record controls preserve caller names even when they overlap callee parameters.
These are source-linked identity laws, not proof of the ownership walker.

## Observational ownership control flow

The full semantic-check path records whole-binding liveness for files containing
classic named-state families. Occurrences use exact resolved binding IDs and
source spans; branch frontiers are independent copies and joins retain only
entry bindings. Return paths and literal Boolean short-circuit paths retain
reachability. Exit facts live in a flat table pool with per-function slices.
The walker is bounded by depth and work fuel; exhaustion loses knowledge.

This is not an enforcement pass. Custom iterators, match/pattern bindings, general writes,
places, captures, call effects and implicit consumption remain coverage gaps.
Unknown operations taint liveness rather than granting permission. Complete
walker coverage alone does not establish borrow safety, state-transition
authority, construction authority or native-effect correctness. Stage1's classic
consuming-transition guard remains enabled until those obligations are met.

Passing native controls under `ownership_control_flow_smoke.sh` cover repeated moves,
independent branch joins, returning branches, lexical shadowing and dead paths.
`darray_extend_reassignment_smoke.sh` separately exercises the same-place fluent
append lowering required to collect observations, including empty inputs and
self-extension at O0/O2; a different target declines with the driver's documented
backend-decline exit code 2 and no emitted artifact. The initial gate wrongly
expected exit code 1 for that intentional rejection. Tracing confirmed both
positive builds/runs succeeded; the earlier positive-failure attribution was
incorrect. This establishes the tested append forms, not general call parity.

The local append control now pushes past the literal's initial capacity and
self-appends 308 elements, checking all 616 resulting entries at O0/O2. The
constructor isolation probe also passes. The regression
`darray_rows_binding_collision_probe.elisa` formerly changed an included stdlib
function's return diagnostic merely by naming a main-local array `rows`. Both
that spelling and the renamed control now compile and run at O0/O2 after the
nominal checker scope fix. This targeted diagnostic repair does not turn the
legacy spelling-based channel into ownership/typestate authority.

The smaller `structural_binding_function_isolation_probe.elisa` reproduces the
error without runtime imports: functions take same-spelled `rows` parameters
with different element types, and a later local uses the scalar element type.
Stage0 accepts its object emission; the fresh seeded Stage1 CLI incorrectly
reports the first function returning `i64` instead of `IsolationRow`.
The first `structural_binding_phase_probe.elisa` checked only `TypeMismatch`,
but the bad finding is `NamedTypeMismatch`. Its apparent full-check success was
a deficient test, not evidence of a bootstrap discrepancy. The corrected probe
checks all error-severity findings and the located diagnostic API too.
The nominal-struct wall reused the last function's structural local-type frame
while resetting only its flat spelling frame. The current fix seeds both frames
per function, records structural local annotations, closes both frames on scope
exit and masks unknown binders via the existing condition/pattern helpers.
`structural_binding_isolation_smoke.sh` requires actual CLI acceptance at O0/O2,
branch-shadow restoration, and continued rejection of a scalar array element
returned as a struct. All these controls now pass on a fresh seeded Stage1;
return diagnostics have not been suppressed.

### Bounded `while` fixed points

Whole-binding liveness now joins the loop entry with the body's back edge until
the head stabilizes. The entry path is retained at the head, including the
zero-iteration possibility for a symbolic condition. Returning bodies contribute
no back edge. Literal-false bodies are skipped; a fully covered literal-true
loop has no fallthrough. Unsupported `break`/`continue` or effects preserve a
conservative reachable, unknown exit instead of claiming non-fallthrough.
Speculative iteration occurrences are truncated; only the stable traversal is
retained, so one source occurrence does not become an execution trace.

The walker uses its shared work/depth limits and a 64-iteration cap. Exhaustion
loses knowledge and never grants consumption. Temporary frontier arrays do not
escape into the long-lived table: only POD fact entries are copied into existing
pools. Native controls cover repeated loop moves, returning bodies, literal
false/true paths and unsupported break. Custom iteration, labeled jumps, full borrow/place
analysis and transition enforcement remain unfinished.

Five imported loop-head algebra laws independently replay (20/20 obligations
including helper obligations); two opposite claims reject. These prove the join
properties used by the algorithm, not its entire AST transfer or termination.
The proof assistant needed matching producer and independent-kernel reduction
of mixed logical operators with Boolean constants. It validates the complete
bounded primitive tree before absorption and rejects missing witnesses, malformed
literals/children, cycles and exhausted fuel in 40 native kernel controls.

### Built-in `for` liveness observations

Plain binders over canonically typed `array`/`darray` bindings and integer ranges
reuse the bounded loop-head join. The iterable/bounds are observed once; each
iteration starts with fresh binder facts. Only the matching entry fact prefix
survives the loop, so shadowing loop binders cannot replace outer owners.
Literal empty ranges skip the body; singleton ranges transfer it once. Other
ranges retain the conservative zero-iteration path, even when literals imply
multiple iterations. Custom iterators, filters and pattern binders remain
unknown. This is liveness metadata, not element ownership or permission to
perform a classic transition.

The shared source-binder lookup now counts all plain `for` variables in source
order and checks the requested name, matching the resolver's global ordinal.
Previously a differently named second variable fell back to a line-only span.
Native controls exercise empty/singleton/repeating ranges, returning bodies,
outer-owner shadowing and paired binders. Two composed join/consume laws replay
14/14 obligations including helpers; the opposite repeated-consume claim rejects.
They establish the Boolean composition, not a proof of the AST walker.

### Canonical consuming-transition prerequisites

`protocol_binding_owned_type` looks up exactly one declared binding row by
`BindingId`. It requires resolved ownership capabilities (including alias-hidden
borrows), a known protocol state in the same canonical family, and an explicitly
affine/linear family. Binding mutability alone does not establish borrow or
ownership authority. These are necessary type conditions, not a move verdict:
provenance, liveness, module authority, native effects and successful transition
implementation remain separate obligations.

`protocol_state_edge_allowed` queries the function-independent relation using a
canonical family declaration and state ordinals. It rejects detached/mismatched
families, derived families, empty/duplicate states, out-of-range ordinals,
malformed/missing/duplicate edge-resolution rows, unknown edge states and duplicate
edges. Same-state preservation needs no explicit edge, but still requires valid
family/edge metadata. Equal names in different modules never share edges.

Native controls cover all pairs of two opposite module-local graphs, owned and
borrowed alias shapes, mutable owning values, nonaffine/linear families and
malformed metadata. Eleven eligibility laws plus their imported predicate replay
28/28 obligations (including imported helper obligations), with general borrowed/cross-family exclusions independent
of other flags; opposite borrowed-alias and cross-family claims reject.
Neither query relaxes the classic transition guard. The proofs establish the
Boolean prerequisite predicate, not the resolver or graph-query implementation.

### Module authority and every-incoming-state edge checks

`protocol_function_has_authority` resolves the actual calling function by its
canonical `DeclId`. It accepts the family owner's module and its `::`-delimited
descendants, matching Stage0's privacy rule. Parent modules do not gain authority
over a child's family; prefix collisions and peers do not gain authority. A
root-owned family is available only at root, not in every module. Operation names
are irrelevant. Invalid/nonfunction caller IDs and detached family rows reject.
This function-level query does not cover global/module-scope construction.

`protocol_all_state_edges_allowed` checks every ordinal in a conservative source
set against the same resolved family graph. Empty source sets mean unknown and
reject; one illegal or out-of-range source blocks the check, irrespective of
order. Repeated legal states do not widen the accepted graph. This helper does
not establish that its supplied states describe the actual runtime value; the
flow/provenance pass must provide that evidence before transition admission.

Native controls cover nested/deep modules, ancestors, peers, similar prefixes,
root authority, invalid declaration IDs, and all-source graph checks. Ten module
and all-path laws independently replay 26/26 obligations including helper laws;
opposite peer/root/one-legal-state claims reject. Writable capability bits also
block owned-type eligibility even if malformed metadata omits its borrow bit.
Classic consuming execution remains guarded until transfer/provenance and
native-effect obligations are implemented.

`ownership_binding_scope_isolation.elisa` generalizes the identity separation laws
to arbitrary owners and serials. Its 21/21 obligations independently replay with
no trusted assumptions, and two opposite alias claims reject. The identity proof
gate hashes these inputs and checks repeated reports. These are canonical-ID
laws, not a proof of the legacy spelling-based nominal checker.

# Protocol values at every boundary

A protocol family such as a command buffer's
`Recording -> Committed -> Completed` is checked the same way by both
compilers. The rules below are what a library can rely on, and
`test/parity/protocol_state_boundaries_smoke.sh` checks each of them on both
compilers with the programs in `test/parity/fixtures/protocol_states`.

### A value is used only in the state its type names

A value's state is the one its type names: a parameter's or a local's
declared type, or the result type of the function a call reaches. Moving a
value into a new local does not change its state; only a transition does.
Wherever a value goes, its state must be the one wanted there:

```elisa
recording: Encoder::Buffer[Recording] = Encoder::begin(commands)
completed: Encoder::Buffer[Completed] = Encoder::wait(move recording)
# argument 1 to "Encoder.wait" expects Encoder.Buffer[Committed], got Encoder.Buffer[Recording]
```

The four places checked, and how each is reported:

| Place | Message |
| --- | --- |
| an argument, owned or borrowed | `argument 1 to "Encoder.wait" expects Encoder.Buffer[Committed], got Encoder.Buffer[Recording]` |
| a declaration's value | `variable "completed" expects Encoder.Buffer[Completed], got Encoder.Buffer[Recording]` |
| a value stored with `<-` | `cannot assign Encoder.Buffer[Recording] to Encoder.Buffer[Completed]` |
| a returned value | `return type expects Encoder.Buffer[Completed], got Encoder.Buffer[Recording]` |

A borrow is spelled with `&` after the type, `mutable` before it when it can
write, and `stack` before that when it borrows a local:
`got stack mutable Encoder.Buffer[Recording]&`. After a wrong value is stored
into a local, later uses of the local are checked against the state it really
holds. In Stage1 the check lives in `src/semantic/protocol_states`.

A family declared with the older `typestate` keyword is not checked this
way: its value changes state in place, through its transitions and the
`ensures` postconditions of the functions it is passed to, so its declared
type does not tell the state it holds. Its own flow checks cover it.

### A read-only borrow keeps the state

Lending a value with `&value` to a function that takes `T&` cannot change its
state, so the value keeps it afterwards. This holds when the borrowed
parameter is passed on to another function, and when it is passed again on
every turn of a `for` loop. A writable borrow, `mutable T&`, may still leave
the value in a different state.

### Passing a value without `move`

A value passed to an owned parameter of a protocol state is given away even
when the call does not say `move`, so it cannot be used afterwards:

```elisa
committed: Encoder::Buffer[Committed] = Encoder::commit(recording)
again: Encoder::Buffer[Committed] = Encoder::commit(recording)
# recording was given away by the first call
```

Stage0 allows leaving out `move` only where the called function consumes
the parameter on every path, as `commit` does with its transition, and asks
for `move` otherwise. Stage1 does not ask yet, so write `move` wherever the
called function might keep the value alive.

### A linear value must be used up

A family declared `linear struct` must reach a function that consumes it
before its scope ends, on every path: a local, and a parameter the function
was given by value, alike. Leaving one alive is refused:

```elisa
committed: Encoder::Buffer[Committed] = Encoder::commit(move recording)
0
# linear value "committed" must be consumed before scope exit
```

The type may be written with its module path, `Encoder::Buffer[Committed]`,
or without it inside the family's module. A borrow, `Buffer[Completed]&`,
does not own the value and need not use it up. Both compilers report the
local at its name and the parameter at its function. Being linear belongs
to the declaration a type name refers to, not to the name: a plain struct
that shares its name with a linear one in another module may still be
dropped.

### Statements before a transition

`transition[S](move p)` may follow other statements in its function, as
long as they run straight through and leave `p` whole:

```elisa
def commit(buffer: Buffer[Recording]) -> Buffer[Committed]:
    _ = Objc::call(buffer.encoder, "endEncoding")
    _ = Objc::call(buffer.commands, "commit")
    transition[Committed](move buffer)
```

Each earlier statement is an expression, a local declaration, an assignment
or a contract. It may read a field of `p` or borrow `p` with `&p`, but it may
not use `p` any other way, move it or any part of it, or contain an `if`,
`match`, loop, block or early exit. Stage1 still refuses anything else around
a transition; Stage0 accepts some of it, such as an `if` that leaves `p`
alone.

### A transition may take a local

`p` may be any parameter the function owns, or a local declared with its
state at the top of the function's body. The local's value may be any
expression, such as a new value built from a parameter the function then
gives away:

```elisa
def waited(work: Work[Queued]) -> Work[Arrived]:
    settled: Work[Queued] = Work[Queued]{stream: work.stream, status: drained(work)}
    _ = move work
    transition[Arrived](move settled)
```

From its declaration on, the local follows the rules above. A borrowed
local, `settled: Work[Queued]& = &work`, does not own the value and cannot
be taken. Stage1 also needs the local's type written out; Stage0 accepts a
local whose type comes from its value.
