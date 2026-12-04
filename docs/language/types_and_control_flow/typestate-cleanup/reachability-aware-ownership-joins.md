# Reachability-aware ownership joins

The Boolean domain now provides `join_reachable_possible` and
`join_reachable_known`. Dead predecessors contribute neither possible ownership
nor missing knowledge; two dead predecessors produce unknown/no possible owner.
Callers must still establish matching BindingIds and actual CFG reachability.
These helpers are not yet an ownership walker or transition admission.

`test/repro/ownership_and_borrowing/control_flow_ownership/ownership_reachable_join_probe.elisa` exhaustively checks all sixteen
Boolean input combinations against a branch-based reference calculation.
`test/proofs/semantic_ownership/ownership_domain_laws/check_ownership_flow.py` now requires 36/36 independently replayed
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

`test/parity/ownership_and_borrowing/affine_and_linear/ownership_binding_flow_stage0_smoke.sh` checks actual fact operations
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
