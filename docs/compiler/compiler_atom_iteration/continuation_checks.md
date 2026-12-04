# Continuation checks (2026-10-21 and 2026-10-22)

## 2026-10-21 continuation checks

The Stage1 product smoke now checks that region-only generic calls and immutable
integer constants in match arms are accepted, while ordinary functions with a
region argument and a shadowing local remain rejected. The new Stage1 smoke passes
against the rebuilt `/private/tmp` product. The
checked-in `bin/elisac-stage1` is older than the current source and must be reseeded
before the product gate can use it.

The driver line-map cache parity smoke passes. Sorted flat-line entries now use an
upper-bound binary search, preserving the last duplicate entry; unsorted maps keep
the linear fallback. Its focused Stage0 benchmark measures 56.1 ms uncached and
2.1 ms cached for 500 lookups across 2,000 map entries. The Stage1 benchmark fixture
currently includes an unrelated parallel-runtime body that the available Stage1
products decline (`for_indices_par`), so that path has no current timing result.

The full self-host gate remains open. Stage1 `-emit check src/driver/elisac.elisa`
timed out twice at the 29-second cap, and a cold Stage0 `--seed -O0` did the same.
Retrying through the running retained server returned HTTP 409 and fell back to the
cold compile before the cap. The incremental semantic-session control passes the
new nested region-store fixtures, then stops at the existing
`complete_empty_body_eligible` expectation; that failure needs a source-current
collector run before it can be classified as implementation or stale-product
behavior. No full self-compilation or sub-10-second incremental-build result is
claimed.


## 2026-10-22 continuation checks

Region-only generic specialization and named integer constants in match arms are
valid Stage1 forms. The Stage1 regression passed all five checking cases and
emitted LLVM for the three positive fixtures using the available product; that
product is stale by source provenance, so this is a compatibility check rather
than a fresh-product gate. Current-source Stage0 integration passed all seven
native region/constant cases in 17.1s. Ordinary non-generic region arguments and
same-named local shadows remain rejected.

`ifc_candidate_is_complete_empty_body` now skips leading newline tokens before
matching its closed `return <literal>` shape. The focused
`incremental_empty_body` atom uses the production lexer and token-span helper,
checks the literal and newline-prefixed forms, and confirms a call body is not
classified as empty; it compiles and runs in 1.32s. The earlier
`complete_empty_body_eligible` failure remains unresolved until the session
control can run against a product built from current source.

The checked-in Stage1 executable remains stale. A fresh self-compilation and the
sub-10-second incremental-build target are still open.

The full checker timing had `check_firm_arg_type_mismatch` at 3.54s on the
expanded compiler. Its extern index was built but the per-call parameter,
compatibility, and protocol lookups still walked all extern declarations. Those
lookups now follow the existing hash bucket chain, with a linear fallback only
when the index shape is stale. The semantic, incremental-empty-body, and
same-name-overload atoms pass together in 3.7s. This focused result does not
replace a full self-check timing.

Fresh Stage1 seed attempts from the native Stage0 product remain over the 30s
cap: `-O3` reached the 6 GiB guard, `-O0` also reached that guard, and raising the
single-build limit to 9 GiB avoided the guard but still timed out at 30s. No
timed-out seed was retried unchanged. The next full-build attempt needs a source
or pipeline optimization before it can be claimed as current.

Bracketed type-region suffixes now retain their expression offsets instead of
discarding the qualifier. The loop element checker uses that metadata to exempt
`sview` elements qualified by a global region, matching Stage0's program-lived
element rule. A local or generic region with the same name cancels the exemption
within its scope. The strict `type_region_suffix` atom exercises the production
suffix recorder used by the first and subsequent bracket arguments;
`loop_program_view` checks acceptance, ordinary-view rejection, and region-name
shadowing. These focused checks do not establish a fresh Stage1 self-compile.

The holder-view provenance helpers now follow AST children without treating eight
levels of nesting as evidence of owned storage or a caller-reference alias. Name
provenance already terminates in the flow table; these traversals do not expand
alias expressions. The strict `holder_view_depth` atom checks deep scalar and
borrowed-view expressions, reference aliases, and wrapped method identity. The
`holder_scalar_deep.elisa` fixture reproduces the old Stage1 false rejection of
twelve scalar identity calls stored into a numeric holder field; Stage0 accepts
the fixture. The source-side proof audit passes. Full proof replay remains
unverified until a fresh strict Stage1 product is available.

The strict `holder_view_wrappers` atom checks that evaluated block results retain
their possible borrowed-view provenance through unary and binary expressions,
field projections, indexing, and slicing. Each wrapper has a scalar control.
The production walker retains child facts rather than replacing them with a
syntax-only lookup that cannot classify the block's result.

The bootstrap's AST-walk visited-set pool now releases oversized tables after
32 consecutive sparse uses, and discards exceptional walks above 16,384 nodes.
Shrinking immediately was rejected because an alternating large/small benchmark
regrew the map on every large walk. With the delayed policy, the focused sparse
reset benchmark measured about 15 ns versus 168 ns for clearing a retained large
map; alternating walks stayed near 79 microseconds with no recurring allocations.
These local measurements do not establish a full-build speedup. The capped full
compiler semantic check still timed out; its allocation profile identifies
repeated call-filled element-state merges as a larger remaining source.

Call-filled element states now gather argument provenance and merge flat states
with direct provenance once. Nested/field-only states retain the sequential
fold, including its sticky unknown verdict and order-sensitive normalization.
A deterministic 500-case comparison checks the result against the prior
sequential fold, including nested fields and parameter dependencies. The
flat eight-state merge benchmark reduced allocations from 2,800 bytes / 14 allocations
to 400 bytes / 2 allocations (about 3.7 to 1.1 microseconds in that focused run).
The source-gathering and full-build costs are outside that microbenchmark.

The focused merge tests used a Go test build with inlining disabled to keep test
compilation within the cap. A normally optimized bootstrap was then built in
capped dependency stages from frozen Go inputs, and the current scope,
holder-view wrapper, and program-view atoms passed against it. Fresh `-O0`
Stage1 seed attempts with both four and two semantic workers still timed out
during analysis at 30 seconds. The worker default remains unchanged; profiles
still show runtime page reuse and zeroing as the dominant costs. A fresh Stage1
product and self-compilation remain unverified.

Generic struct parameter-provenance layouts no longer reserve map slots for
fixed numeric and boolean fields once type shapes are frozen. Unresolved and
generic fields remain in the capacity hint, and substitution/traversal order is
unchanged. On a 130-field generic fixture with one retained view, the focused
benchmark fell from 27,527 bytes / 7 allocations to about 1,100 bytes / 5
allocations. Tests cover scalar, view, and reference generic arguments with both
frozen and unfrozen type shapes. This allocation result is not a fresh Stage1
seed or an end-to-end build timing.
