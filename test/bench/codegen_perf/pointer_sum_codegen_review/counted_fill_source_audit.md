# Current counted-fill source audit

## Alias metadata safety

The runtime declaration intentionally leaves `arena_alloc` without an LLVM
return `noalias` attribute. `Arena.end` and `Region.count` are public mutable
state, so a caller can rewind an arena while keeping an earlier pointer and
then allocate overlapping storage. A malloc-style return `noalias` promise
would let LLVM assume those pointers cannot alias and could miscompile valid
source programs. Keep the attribute disabled unless the allocator state and
user overrides enforce disjoint lifetimes; optimize with narrower, locally
proven alias facts where available. This is a correctness constraint on any
alias-driven speedup, not a performance regression measurement.

## Cross-language fixture semantics and Clang control

`darray_counted_fill.elisa` intentionally starts with an empty DArray and does
not call reserve; the optimization under review is whether `FastPushCursor`
inserts one reservation and lowers the push loop efficiently. The comparison
Zig, Rust, and C fixtures explicitly reserve capacity for the same element
count. Therefore this workload measures both the Elisa reserve transformation
and the generated loop, while their fixtures start from reserved storage. For
loop-only parity, compare the emitted loops after reservation (or add a
reserved Elisa control); keep the existing unreserved fixture as the
transformation test.

The Clang 23.1.3 O3 control (`-mcpu=apple-m5`) for the C fixture emits a
vectorized fill and sum. Its fill loop writes eight `i64` values per backedge
using four `<2 x i64>` stores and has no per-element capacity check; its sum
uses four `<2 x i64>` accumulators and a scalar tail. Assembly uses NEON vector
stores for fill and paired vector loads/adds for sum. This is a stronger fill
loop code shape than Zig's saved scalar indexed-store loop, so the target
comparison should distinguish scalar-loop parity from LLVM vectorization.
Artifacts: `/private/tmp/darray-counted-fill-clang.ll` (SHA-256
`a67b43e0a91af3ed49c349a420ad582b7ba4e891d9f2ef56460866ab1476e368`) and
`/private/tmp/darray-counted-fill-clang.s` (SHA-256
`070a7b4a8cb44ec21047c80abd190f9513aa083a1cf7088b3ad0fc931959f78f`).
These are static compiler outputs, not timing evidence. Rust retains its
capacity/grow check and length store in the push loop; its sum is vectorized.

Static review of `FastPushCursor` found no concrete soundness hole for this fixture. The fast path is gated on a fresh unaliased local DArray, scalar elements, exactly one direct push, a literal positive bound within the reserve cap, a zero-based ascending `..<` range, and a loop body limited to the proven straight-line forms. Count reads disable deferred cursor mode. The lowering caches the post-reserve items pointer, biases it by the existing count, indexes stores with this loop’s induction value, and publishes the final count once at loop exit. The narrow contract still depends on the body whitelist and eligibility checks staying fail-closed.

The expected optimized output must still be verified in a current Stage1 O3 build. In LLVM IR, confirm one reserve before the loop, no hot-loop capacity/count header loads, grow edge or per-push count store, a store indexed by the range induction value, and one final count publication. In target-native assembly, compare that loop with Zig’s indexed store, increment, compare and branch at `build/perf-ir-comparison/current-darray-counted-fill/zig.s:153–163`; Rust’s matched loop at `rust.s:83–95` retains the capacity check, grow call and length store. Check that LLVM promotes the emitter’s counter allocas and canonicalizes the cached pointer/index operations. These are acceptance criteria, not observed Elisa machine code; the current Stage1 seed still fails before object emission.
An earlier isolated source snapshot (`2e03e4a94c187dcd992910f4c7a59387425c7edc190ccc498180c96ba03cee18`) also failed before object generation; its historical log is `/private/tmp/elisa-stage1-snapshot-r30.log`.

## Frozen-source gate after the byte-cap and reserve-policy changes

I copied `src/`, `elisacore_std/`, and `manifest.json` to
`/private/var/folders/k7/71kp36qd5_q9_tfp77s2vqzc0000gn/T/elisa-src-pin-20261019-p3i_a4ej`.
The content hash before and after the copy, and before and after the semantic
gate, was `a73ea156621e3d4a6342ac1c89a5df61f07431ca60f7ab795933f411fec043ef`.
The clean Core Stage0 compiler SHA was
`c8010a364e5b075a234b6f0e2e085053e3de2d4cad4322b5190569f20d513d04`.
`elisac -emit semantic src/driver/elisac.elisa` exited 1 before backend
emission; the log is `/private/tmp/elisa-semantic-frozen-a73ea.log`. This
snapshot includes the 64 MiB logical appended-payload cap, the ABI-stride-aware
trip cap, and the reserve helper selection that uses
`darray_grow_callee(true, ...)` for compiler-inserted geometric reserves.
The three shared-pool region inference diagnostics and the old dotted
`LoopPrereserveLimits` namespace diagnostics were absent. Remaining findings
include 52 StoreThrough reports, 11 failed ensure postconditions and 23
unproven invariant notices. No Stage1 object, LLVM IR or assembly was emitted.

The 64 MiB cap bounds the requested appended payload, not necessarily the
rounded backing-allocation delta when an already-large DArray crosses a growth
boundary. The geometric reserve now matches repeated-push capacity rounding;
that can allocate more than the logical payload before the loop begins. Treat
this cap as a payload bound unless the pre-reserve path also checks the rounded
capacity delta.

## Isolated EASM-label Stage1 seed

The R3-label snapshot (`/private/tmp/elisa-stage1-generic-294e5f91-20261019-r3-label`)
used source-capture map SHA-256
`ab40a7fd9dd4d0af6be705f115080271321c2ee8e625c9599349d8ceb66ff7ac`, with
matching before/after inputs, and pinned Stage0 SHA-256
`191fc072361b79932e26397354e641270e45cb939aaa74fc64242d030b44343b`. It
exited 1 after 286 seconds with 73 diagnostics and no object or product. The
captured-source diff against R2-EASM is limited to `src/backend/easm/easm_model.elisa`,
so this isolates that EASM label/proof change; the semantic table/context
lifetime reports and ownership-flow/lookup proof failures remain. The full log
and diagnostics are in that snapshot's `seed.log` and `diagnostics.json`.

The checksum-pinned exploratory Core Stage0 counted-fill artifact
(`/private/tmp/elisa-incremental-goal-ir-20261019/count-elisa-stage0.ll`,
SHA-256 `ceb58f20bd9ba67706604a87abc838d68fced0b9ab314b64358e8062c66627ed`)
still has a capacity comparison and grow edge on each push, and stores the
count-derived index in the loop. It therefore does not meet the FastPushCursor
acceptance criteria. This binary predates the current lowering and cannot
validate it; current Stage1 O3 IR and assembly remain unavailable. The same
fixture's Clang control vectorizes its fill, while the saved Zig fill is scalar
and Rust retains its grow/check path. These are code-shape observations only,
not timing results.

## Current live-source Stage1 seed

Snapshot `/private/tmp/elisa-stage1-live-6c4f8d7c-20261019` used source SHA-256
`6c4f8d7cf7a50e4b2f53ef26aa1ab759b2f8cdbb6cdb7e3f6cb6228b4ec06b9d`, matching
before and after the build, with pinned Stage0 SHA-256
`191fc072361b79932e26397354e641270e45cb939aaa74fc64242d030b44343b`. It
exited 1 after 287 seconds with no object or product. Its log reports 72
diagnostic lines, including the remaining `semantic_api` table/context lifetime
errors, ownership-flow/lookup proof failures, and unrelated declaration and
codegen lifetime errors. The live tree received proof-ensure additions in
`assoc_index_impl_scope.elisa` and `assoc_index_membership.elisa` after this
snapshot; these are a narrow semantic-only delta. `src/backend` matches the
snapshot byte-for-byte (directory SHA-256
`2cd8ee55ba0035c699dd78ba3a01214a4d2467000ee0a5e9c2ceb865dfdd84a8`). Thus
the seed provides no Stage1 IR/assembly, but its backend provenance would be
usable for a fixture compile if it produced a Stage1 executable. The failed
gate leaves the current `FastPushCursor` O3 code shape unverified.

## Newer exact-source Stage1 attempt

Snapshot `/private/tmp/elisa-stage1-current-6d906732-20261019` used source
SHA-256 `6d9067324cc90ef566ec2bbde95a4dc3098edc649f39c306c89ba53bc0abf65f`
and source stat fingerprint `d483056cf0f37cdd33417bbfcc9c092484093dfe520f586a95bda421003c6500`;
both matched before and after. Its build recipe hash and stat fingerprint also
matched. It used the pinned Stage0 SHA-256
`191fc072361b79932e26397354e641270e45cb939aaa74fc64242d030b44343b`, exited 1,
and produced no object or product. The seed log contains 69 matching
`call may store`, unproven-ensure, or invariant diagnostic lines; those include
22 backend lifetime notices matching R3's backend sources. The log does not
establish that those notices caused the exit. Fourteen unproven ensures are
reported as errors by the semantic severity mapping. The current live source
subsequently simplified `declaration_name_position_lookup.elisa`, so its five
unproven ensures from this seed no longer describe the live file. The log is
`/private/tmp/elisa-stage1-current-6d906732-20261019/seed.log`; IR and assembly
are still unavailable. The full input manifests differed in the external
linker probe cache and seed-configuration fields, so this is source/recipe
stable evidence, not full-manifest-equal evidence.

## Stage0 assembly loop comparison

The Stage0 assembly at `/private/tmp/elisa-incremental-goal-ir-20261019/count-elisa-stage0.s`
shows the same hot capacity-check branch as its IR: `cmp x8, x26` / `b.hi`
skips the grow path only when capacity is available; the loop body then performs
`str x26, [x19, x26, lsl #3]`, updates the count register, and checks the loop
bound. Its cold grow path expands into many arena/reallocation checks. Zig's
saved fill loop is the compact scalar sequence `str [base, index, lsl #3]`,
`add index, #1`, `cmp`, `b.ne`, with no push-capacity branch. Rust's scalar fill
body stores the element and updated length each iteration, compares capacity,
and branches to `RawVec::grow_one` on exhaustion. Clang's control uses NEON
vector stores for eight elements per backedge. Stage0 therefore retains a
per-push capacity branch that Zig's saved loop does not, and misses Clang's
vectorized fill shape. On the successful path, Stage0 keeps the count in a
register, while Rust stores the updated length each iteration; both retain the
capacity check and grow path. These are structural comparisons of the saved
artifacts, not runtime measurements, and they do not describe the current
FastPushCursor lowering.

## Frozen current-source candidate after EASM proof edits

The snapshot `/private/tmp/elisa-stage1-current-db78e7aa-20261019` used source
hash `b5f8d3476f293556ce47e673b28c28462748048f96a5c6d473ff37eeeeefc257`.
Source hash and stat fingerprint, and build-recipe hash and stat fingerprint,
matched before and after the seed. It used pinned Stage0
`191fc072361b79932e26397354e641270e45cb939aaa74fc64242d030b44343b`, returned
1 after about 12 minutes, and produced no object or product. Its log contains
12 failed Ensure postconditions, including EASM label/compose and iterator
alias proofs, plus semantic API region-annotation, type, and lifetime
diagnostics. The live tree later changed `easm_compose_text.elisa`, so these
results apply only to the frozen snapshot. Full output is in its `seed.log`;
this run provides no Stage1 IR or assembly.

## LLVM loop-interleave factor probe

The isolated sweep at `/private/tmp/elisa-interleave-sweep-20261019/` extracts
`repeated_sum` from Stage0 O0 IR (input SHA-256
`2ca157a0…`, extracted IR `16f7a0d5…`) and runs LLVM 23.1.3 O3 plus `llc`
for `arm64-apple-macosx27.0.0`, CPU `apple-m5`, `+neon,-sve`. With vector width
2, forced interleave counts 1, 2, 4, and 8 process 2, 4, 8, and 16 `i64`
values per vector-body backedge. Unhinted O3 selects count 4. The count-8
assembly has eight vector accumulators and no stack spill traffic in this small
loop; its 16-value trip matches the saved Zig sum loop, while saved Clang and
Rust loops process 8 values per trip. The probe has no runtime measurements and
uses extracted Stage0 IR, so it does not establish a current-Stage1 speedup.

The setting `LLVMPassBuilderOptionsSetLoopInterleaving(options, 1)` at
`src/backend/target_machine/codegen_target_machine.elisa:580` enables loop interleaving; it
does not select factor 1. The current Stage1 source has `by interleave(8)` and
`by interleave(16)` metadata paths, but the Go Stage0 bootstrap rejects this
syntax, and no current Stage1 product has emitted the fixture. The factor-8
result is therefore an A/B candidate, not a justification to change LLVM's
default cost model.

The Stage1 metadata path is present in source: the parser accepts only factors
8 or 16, `codegen_stmt_loops` admits plain ranges or named DArray iteration with
one binder, and `tag_loop_interleave_count` attaches
`!{!"llvm.loop.interleave.count", i32 N}` to the loop latch. This confirms the
intended mechanism at source level, but not that a saved compiler product emits
the hint for the benchmark fixture.

## Latest exact-source seed attempt

The 2026-10-19 seed in `/private/tmp/elisa-stage1-goal-20261019/` used the
resolver-patched Core bootstrap SHA-256
`94dfe67385084b5ca2c3667687cefd129a5e014b583b985317ada964d4193378` and the
current source-tree SHA-256
`682da72efe1978c6c65757208c5008cb294bf1705c465d655ca77a1dd97e5469`
(stat fingerprint `e02d81e376d2eb2cc1bc26cb4ee334a6566fa6f1a511fbd97f78dac9ec599168`).
It exited 1 before object generation. Remaining errors include `semantic_api`
region/type mismatches and lifetime escapes, an AST file-region mismatch in
`elisac_source_probes`, an `input_source` escape in `incremental_function_facts`,
ownership-flow proof obligations, and EASM/codegen lifetime and proof findings.
The log is `/private/tmp/elisa-stage1-goal-20261019/seed.log`; it emitted no
Stage1 IR or assembly, so the current FastPushCursor output remains unverified.

The counted-fill fixture's accumulator header does not bypass the ordinary
`Stmt.For` lowering: `for_bind` is the loop modifier (`mutable`/`parallel`),
while the accumulator is represented by the loop-header wrapper. The loop
therefore reaches `emit_loop_prereserve`; for this fixture its literal
`0..<4,000,000` range and single scalar `push` satisfy the direct-index
candidate checks. The current emitter is intended to bind that range counter,
store through the once-biased items pointer without the hot capacity branch,
and commit `final_count` after the loop. This is a source-path audit only.
The older Go Stage0 artifacts retain the capacity branch because they predate
this FastPushCursor lowering; they do not establish whether current Stage1 emits
the intended loop.

## Clang interleave-count timing probe

The isolated C benchmark in `/private/tmp/elisa-interleave-timing-20261019/`
compares the saved Clang, Rust, and Zig sum kernels against the same C kernel
compiled by Clang 23.1.3 with
`#pragma clang loop vectorize(enable) interleave_count(8)`. The generated
factor-8 assembly processes 16 `i64` values per vector-body trip using eight
NEON accumulators, without stack spills. In 15 randomized-order trials over a
shared 64 MiB input, median time was 0.0191 ns/byte for the factor-8 C kernel,
0.0205 for Clang default, 0.0215 for Rust, and 0.0230 for Zig. The ranges
overlap substantially, so this is suggestive evidence only; it is one process,
one machine, and a C pragma experiment, not a measurement of Elisa or proof
that factor 8 is generally better. Checksums matched across all four kernels.
The exact samples are in `timing.json`; `factor8.ll` and `factor8.s` record the
compiler output. A larger 21-trial run in `timing-large.json` used a 256 MiB
array: median ns/byte was 0.012865 for default Clang, 0.012808 for Rust,
0.012838 for factor-8 C, and 0.014081 for Zig. The factor-8 median is effectively
tied with Clang and Rust; its individual range overlaps all three. This does
not support selecting factor 8 as a general speed win, though it does show no
large regression on this sum kernel. The result still uses the saved native
libraries and a single machine/process, not Elisa Stage1.

A further control compiled the same C loop with only `interleave_count(8)` and
no `vectorize(enable)`. Its optimized AArch64 assembly was byte-for-byte equal
to the `vectorize(enable) interleave_count(8)` assembly. The loop still has
vector width 2, eight accumulators, and 16 `i64` values per backedge. Thus the
interleave-count hint alone is sufficient for LLVM to vectorize this sum loop;
that matches the advisory metadata form in Elisa source. Files are
`factor8_hint_only.{c,ll,s,o}` and `factor8_hint_only.dylib`.

## FastPush lowering source audit correction

A prior audit incorrectly treated the right-hand names in optional `is` tests in
`codegen_container_ops.elisa` as undeclared variables. Elisa binds those names
when the optional has a value; the source-shape checks in
`test/proofs/backend/darray_lowering/check_backend_fast_push_cursor.py` also expect these guarded paths.
The direct push uses a zero-based range index with `direct_items`, which was
biased once by the pre-loop count in `codegen_stmt_for_shapes.elisa`. It omits
per-push count publication by design; after the matched loop shape returns
`Open`, `codegen_stmt_loops.elisa` writes `FastPushCursor.final_count` to the
array header. This resolves the suspected source-level count bug. It does not
replace inspection of current Stage1 IR/assembly or runtime comparison, which
are still unavailable.
