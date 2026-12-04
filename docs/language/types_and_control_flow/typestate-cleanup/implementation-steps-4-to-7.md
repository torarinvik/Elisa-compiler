# Implementation sequence: steps 4 to 7

## 4. Derived-state hardening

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

## 5. Fallible operations and terminal obligations

Each outcome needs a checked state contract: success, failure, early return, and
cleanup. Verify terminal obligations on all exits. Test zero iterations, repeated
iterations, partial transition failure, and resource escape through aggregates.

## 6. Deprecate positional aggregate-slot syntax

Inventory `T[&]`, `T[!]`, and `T[?]` uses. Specify explicit nullability/refinement
replacements, preserve their guarantees, add compatibility diagnostics, migrate
libraries and compiler sources, then remove the syntax. These markers are not
protocol states and must not be mechanically converted into named states.

## 7. Proofs and WasmBrowser dogfooding

Prove the state-set join/transfer properties, construction non-forgeability,
transition preservation, and alias invalidation alongside implementation. The
proof assistant's missing features are implementation work, not a reason to admit
an unproved claim. Tests and compiler acceptance are not kernel proofs.

Start WasmBrowser migration with cache/catalog transactions and native-resource
lifecycle boundaries. Preserve existing value, FFI, and runtime gates; add
negative compile tests and runtime controls for each migrated lifecycle. A
protocol-state proof alone does not prove filesystem durability or OS behavior.
