# Counted-fill source audit: 2026-10-19 attempts and probes

## 2026-10-19 exact-backend Stage1 seed attempt

The isolated run at `/private/tmp/elisa-semantic-fixes-current/` used source
SHA-256 `4ca5153db650dae57c0dbf866e0bf361afd02bc12436eb50952b2cbc7b5b6474`,
stat fingerprint `d93fc65fb98cc3fe7a03fa46525946ef86d659bfa4e6a916bb27f539893c8860`,
and build recipe SHA-256
`f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`; preserved
before/after input records match. The run exited 1 before producing a compiler
product or usable object/IR/assembly. Its log reports the known `semantic_api`
region/type/lifetime errors, the source-probe region mismatch, plus ownership,
EASM, and codegen proof/lifetime findings. The log is `seed.log`. The five
relevant FastPush backend files (`codegen_container_ops`,
`codegen_stmt_for_shapes`, `codegen_stmt_loops`, `codegen_loop_prereserve`, and
`codegen_struct_table`) are byte-identical between that snapshot and the live
checkout at review time. A directory diff also found no other backend source
differences in that snapshot.
This qualifies the failed analysis only for source snapshot `4ca5153`; the live
tree has newer semantic edits. Generated machine code remains unverified.

The canonical `bin/elisac-stage1` and `build/elisac_stage1.o` also exist, but
are dated 2026-10-11. The binary SHA-256 is
`26aa2625f28cc2f0adabe9a6f6255376f3198313fb55480e1ea49f8261b3e946`; it predates
the current source and is not used as current codegen evidence.

## 2026-10-19 e54 exact-backend Stage1 attempt

The frozen run at `/private/tmp/elisa-semantic-fixes-current/` captured source
SHA-256 `e54bc0f60647b991bdf56db33411b751907c12be5d16b188daaeaab52007952c`,
stat fingerprint
`1e051c5781f09b1533429048f9eae0cd608d7054b434e9e2e38f90ce28d4b5b0`, and
build recipe SHA-256
`f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`. Before
and after source, stat, and recipe provenance match. It used the pinned Core
Stage0 binary SHA-256
`191fc072361b79932e26397354e641270e45cb939aaa74fc64242d030b44343b` and
exited 1 without a Stage1 object or product. The gate record is
`/private/tmp/elisa-semantic-fixes-current/gate-e54-result.json`; the log is
`seed-e54.log` in that directory.

The captured `src/backend` tree is byte-identical to the live checkout. Across
the full `src` tree, only `semantic/check_firm_arg_type_mismatch.elisa` and
`semantic/check_uninitialized_zeroed.elisa` differ. The seed therefore
confirms that the current FastPush backend sources were accepted far enough to
reach semantic and backend lifetime/proof diagnostics, but it provides no
current LLVM IR or assembly. Remaining diagnostics include the
`semantic_api` session/table region mismatch and local-storage escapes, the
`elisac_source_probes` AST region mismatch, an `incremental_function_facts`
input-region escape, ownership proof obligations, and EASM/codegen lifetime
findings. This evidence applies to the captured snapshot only; current
FastPushCursor machine code remains unverified.

## 2026-10-19 forward-bool bootstrap Stage1 attempt

The later frozen run at
`/private/tmp/elisa-stage1-forward-bool-66a1cf93-20261019-r1/` used source
SHA-256 `358ee26e7a354ddb192d4e37a26664c1a0a6a2fb48c2937f0fd0169e7faabf73`,
stat fingerprint
`84d68076cca97e618bcef5ace3bcc7624442af5bd7750073d1049922a695a3ba`, and
the same build recipe SHA-256
`f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`. Before
and after provenance match. It used Core Stage0 SHA-256
`0b720222d99686cd8244f7cbceccb5d0ace3516ff5890c2379d2f9ed68acbe6f` and
exited 1 after 188.7 seconds with 87 diagnostic records and no Stage1 object
or product. The gate is `gate-result.json`; full diagnostics and log are
`diagnostics.json` and `seed.log` in that directory.

Its backend differs from the live checkout only in `easm_compose_text.elisa`
and `easm_model.elisa`; the FastPush lowering files match. This is still not a
whole-tree current-source build: the captured `src` differs from live in 15
files, including semantic API and source-probe inputs. The diagnostics include
ownership lookup proof failures, semantic API session/table lifetime escapes,
the source-probe region escape, and EASM/codegen proof and lifetime findings.
No LLVM IR, assembly, or Elisa runtime result was produced, so this seed does
not change the performance comparison.

An adjacent legacy pair exists at
`/private/tmp/elisa-stage1-current-6d906732-20261019/darray_counted_fill.ll`
and `darray_counted_fill.llvm23-m5.s` (SHA-256
`e09f31ac5d0a34e2883208e75fd2e153337b63bd6a4026d3a08fba4e06bd2397` and
`635b7aae3481e235baaf031d4519a63808289e732c1af8592933801b56874122`). The IR
contains a per-push `darray.push.capacity.ok.not.not` branch and grow path.
There is no adjacent command or artifact manifest tying these files to the
failed Stage1 seed; its `build/` and `bin/` directories are empty. The block
names also predate the current `push.cap.ok` lowering. Treat this pair as an
unqualified older-codegen baseline, not current FastPush evidence.

## Counted-fill Clang interleave control

To test whether a larger loop hint helps the fill specifically, I compiled the
tracked C fixture (`darray_counted_fill.c`, SHA-256
`8ad2952a2ed84b7c91990dea93f88b03470eb7e946b59a261c84a74f1f006718`) with
Clang 23.1.3, `-O3 -mcpu=native`, adding only
`#pragma clang loop interleave_count(N)` before the push loop for N = 2, 4, 8,
and 16. The baseline is the same C source with no pragma. All generated loops
vectorize at width 2: the default and N=4 assembly are byte-identical and
process 8 `i64` values per backedge; N=2 processes 4, N=8 processes 16, and
N=16 processes 32. The larger factors increase static loop-body size; N=16
also adds callee-saved vector-register traffic. Assembly and IR are saved in
`/private/tmp/elisa-fill-factor-sweep-20261019/`; `timing-fill-processes-31.json`
contains each binary hash and randomized trial order.

In 31 randomized whole-process runs, median times were 6.029 ms (default),
6.442 (N=2), 6.245 (N=4), 6.069 (N=8), and 6.283 (N=16); Zig ReleaseFast was
7.548 ms and Rust opt-level 3 was 8.107 ms. Checksums matched. The middle 50%
of all C runs fell below Zig's middle 50%, but the samples include process
startup, allocation, fill, sum, and printing, and full ranges overlap. The
default and N=8 medians are nearly tied, and N=16 has no measured advantage.
This makes the existing N=8 Elisa metadata path a reasonable A/B candidate for
the counted fill, but does not justify forcing it or N=16. The C loop is a
control only; no current Elisa Stage1 IR or timing exists to show that Elisa's
direct-index path vectorizes the same way.

## 2026-10-19 record-view Core bootstrap attempt

The record-view run at
`/private/tmp/elisa-stage1-record-view-ea4e03e6-20261019-r1/` captured source
SHA-256 `358ee26e7a354ddb192d4e37a26664c1a0a6a2fb48c2937f0fd0169e7faabf73`,
stat fingerprint
`ca48e6bbbfed34c9ce7599dfa7fd769c7fa82ed53185131cdd5fc85a4c43f5d6`, and
recipe SHA-256
`f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`. It used
Core bootstrap SHA-256
`8d7f0b902e5cfec40145a265d9a02ff75e14f0aea0f431a944ae2526a15e6d4b`; the
before/after inputs matched. The attempt exited 1 after 212.6 seconds with 69
diagnostic records and no Stage1 object or product. The gate is
`gate-result.json`, with full diagnostics and log beside it.

This is the same frozen source baseline as the forward-bool attempt above,
with a different Core bootstrap. Its FastPush lowering files match the live
checkout; only the two EASM files differ within `src/backend`. The source tree
still differs from live in 15 files, so the run cannot qualify current-tree
codegen. Remaining diagnostics include `codegen_declare` (8), `codegen_call`
(4), EASM compose (7), EASM parse and `semantic_api` (6 each), and one
`incremental_function_facts` input-region escape. Ownership proofs and other
cleanup/block lifetime errors also remain. It produced no LLVM IR or assembly;
current FastPush machine code remains unverified.

## 2026-10-19 direct Stage0 counted-fill baseline

I compiled the tracked Elisa counted-fill fixture directly with the pinned Core
Stage0 binary from the record-view seed (binary SHA-256
`8d7f0b902e5cfec40145a265d9a02ff75e14f0aea0f431a944ae2526a15e6d4b`):
`elisac -emit llvm -O3`. The emitted IR is
`/private/tmp/darray_counted_fill-stage0.ll` (SHA-256
`ab10a37f0bcf38943ac54f8be406167ecea544679ba9509b084b3a32661e6868`); lowering
with LLVM 23 `llc -O3 -mcpu=apple-m5` produced
`/private/tmp/darray_counted_fill-stage0.s` (SHA-256
`48e54e03ec4ee692535045175ac58b7a0d7c6aa77487305b0e629dfc685712f3`).

This is a fresh, reproducible Stage0 baseline, not output from the current Stage1
source. LLVM vectorizes the checksum to four `<2 x i64>` accumulators and eight
values per backedge, but the fill loop still has a capacity compare/branch every
push and enters the shared growth CFG on the false edge. Its hot path stores via
`[items, count, lsl #3]`, increments count, and checks the loop bound after that
capacity branch. Zig ReleaseFast emits the fill as the simpler four-instruction
loop `str; add; cmp; b.ne`, with no per-push capacity check. Rust O3 keeps a
`Vec` capacity test and count publication in its loop, with a growth call on the
slow path. The checksum vectorization matches the earlier C/Clang and Rust
shapes; the fill loop does not match Zig's shape yet.

This is the concrete target for the current FastPush work: eliminate the repeated
capacity/growth branch while preserving the final count and nonzero-base semantics.
The current Stage1 build attempt (snapshot `c62599a`) was stopped by the 6 GiB
memory guard before producing diagnostics or an object, so these observations
cannot confirm whether current FastPush emits that target shape. The Core
Stage0-generated assembly is useful as a baseline only; it must not be reported
as current Stage1 output.

## 2026-10-19 current-backend Stage1 bootstrap attempt

I captured a frozen tree at source SHA-256
`e57cc38b7e3b192a6c209029f7cb9e11798535e48f14e8fd5321462018ee4430` and recipe
SHA-256 `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e` in
`/private/tmp/elisa-stage1-snapshot-current-20261019-r73-fastpush/`. The pinned
Core Stage0 bootstrap was `fe96f432eeb205c9ed883b594fb7144cd9aaa9084f6435a83f199f39ba530cd2`.
I set the compiler-self-build optimization to `-O2` and the RSS cap to 8 GiB;
the build ran about 230 seconds and exited 1 on semantic region/lifetime
diagnostics, not the memory guard. The source/stat/recipe fingerprints recomputed
after the attempt exactly match the pre-build values. No Stage1 object, product,
or workload IR was produced.

The tail diagnostics include `elisac_source_probes.elisa:285` argument 22/23
region escapes and `semantic_api.elisa` argument-2 escapes at lines 107, 871,
889, and 994. Since the capture, live source advanced to SHA
`3ecd69adcd391e909b2c60826552e442a771f76fe5b15dfd630f295ac839065f`; the
attempt includes the same `src/backend` and counted-fill fixture bytes, but is
not a full-current-tree result. Reducing bootstrap optimization avoided the
previous RSS guard stop, but current FastPush IR remains unavailable until the
semantic gates pass in a newer pinned tree.

## 2026-10-19 latest-tree Stage1 bootstrap attempt

I repeated the bootstrap from a fresh frozen snapshot at source SHA-256
`3ecd69adcd391e909b2c60826552e442a771f76fe5b15dfd630f295ac839065f` and recipe
SHA-256 `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e` in
`/private/tmp/elisa-stage1-snapshot-current-20261019-r74-fastpush/`. It used the
same pinned Core Stage0 binary (`fe96f432…`), `-O2` for the compiler
self-build, and an 8 GiB memory cap. It exited 1 after roughly four minutes on
source diagnostics; the guard did not stop it. The source/stat/recipe fingerprints
recomputed after the attempt exactly match the pre-build inputs. The temporary
build and product directories are empty.

The last diagnostics again include the `elisac_source_probes.elisa:285`
argument-22/23 region escapes and `semantic_api.elisa` argument-2 escapes at
lines 107, 871, 889, and 994. This confirms those wrapper lifetime diagnostics
remain in the latest captured tree, even though the `resolve_scope` and
`semantic_types` resolver-surface edits are included. No Stage1 product or
counted-fill IR/assembly was produced. The next useful build should wait for the
source-probe/API region fixes, then recapture the tree and retry; another
optimization-level change alone is not supported by this failure.

The remaining wrapper error has a source-level signature mismatch: the snapshot-aware
diagnostic API ties `Ast::File&` to the diagnostics output region (`@output`), and
its collector sibling ties the read-only `Ast::File&` to the mutable `SymbolTable`
region (`@destination`). The parser owns AST side tables in the longer-lived source
region, while the diagnostics/table are intentionally reclaimed in nested regions.
The API/compiler-fix thread has been given this decoupling target (`@file` for the
AST input, independent from table/diagnostic output regions); it must also preserve
the synchronous lifetime of lookup session/context captures. This is the current
bootstrap prerequisite before a Stage1 counted-fill comparison can be produced.

## 2026-10-19 FastPush source audit (no emitted output)

A follow-up audit corrected an initial misread of Elisa's optional pattern
syntax: `optional is name` binds the unwrapped value, so identifiers such as
`direct_counter_slot`, `initial_count`, `push_cursor_slot`, `biased_items`,
`cached_items`, and `updated_cursor_slot` are valid bindings, not missing locals.
The direct counted-fill path biases the reserved items pointer by the existing
count, uses the zero-based range induction value for indexing, and publishes the
precomputed checked final count (`base_count + trip count`) once at loop exit.
Its fail-closed eligibility checks keep unsupported bodies on the normal push
path. No source repair is indicated by this audit.

This confirms the intended code shape statically, but current Stage1 LLVM IR and
assembly are still unavailable: recent full-tree bootstraps exit on semantic
region/proof diagnostics before emitting the fixture. The Zig-like hot loop
therefore remains a design target until a current Stage1 build produces it.

## 2026-10-19 current-tree Stage1 retry after API region split

I froze the shared source tree at SHA-256
`6459ca9ae48f5357d00ba32e263e7a1570ce8abec03b3244c6c51f7933892d86` in
`/private/tmp/elisa-stage1-current-fastpush-20261019-r1/` and confirmed the
FastPush backend files and semantic API/source-probe inputs match that snapshot.
The seed used the Core Stage0 binary `c8010a364e5b075a234b6f0e2e085053e3de2d4cad4322b5190569f20d513d04`,
`-O2`, and an 8 GiB RSS ceiling. It ran about four minutes, then exited 1 with no
Stage1 object or product. `inputs.json` records the tree and build recipe hashes.

The API region split changed but did not clear the relevant diagnostics:
`semantic_api.elisa:895` expects `mutable SymbolTable& @semantic_table` but gets
`SymbolTable`, then reports region escapes through arguments 22/23;
`elisac_source_probes.elisa:285` still reports arguments 22/23 escaping
`semantic_gate`. Other visible diagnostics include an inferred-region value
stored into a longer-lived table at `semantic_api.elisa:866` and function-local
storage escapes through argument 2 at lines 107, 871, 889, and 994. These exact
findings were sent to the API and incremental-compilation owners. The retry
produced no counted-fill IR or assembly; once those gates are fixed, the next
comparison should inspect the FastPush loop before running Zig/Rust timing.

## Excluding the older 6d906 counted-fill IR

I found `/private/tmp/elisa-stage1-current-6d906732-20261019/darray_counted_fill.ll`
and its Apple M5 assembly, which retain a capacity test and per-trip count stores
despite a 32,000,000-byte pre-reserve. This is not evidence about the newer
FastPush source. The Stage1 binary copies in the nearby snapshots all hash to
`26aa2625…`; their embedded provenance records source tree `ca7db887…`, revision
`f7b6c4a…`, and a 2025-10-11 build. That product predates FastPush, and no manifest
ties the 2026-10-19 IR file to a newer compiler binary. Keep it out of current
Stage1 comparisons; it is only a stale-product reference shape.

## 2026-10-19 current-tree retry after explicit table-region edit

The next frozen snapshot is `/private/tmp/elisa-stage1-current-fastpush-20261019-r2/`;
its source tree SHA-256 is `512a170234421bfdfa76e587a7d5f55bb5731cd51d7556623647494eb6bfd8f0`
and its recipe SHA-256 is `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`.
The run used Core Stage0 binary `775bd21841993d247b1c6c87153b2f5f987a5f572fed3286f2ee82481f7cfc13`,
`-O2`, and an 8 GiB RSS ceiling. The frozen input check passed after the run, but
Stage0 exited 1 and produced no object or product. This bootstrap is marked
regressed by its own qualification manifest (+20 ownership proof diagnostics),
so this attempt is diagnostic only.

It exposed an invalid annotation in the table-region edit:
`semantic_api.elisa:894` reports that `@semantic_table` is valid only on a
function return type, not on a named value. At line 895, the callee still expects
`mutable SymbolTable& @semantic_table` and receives a `SymbolTable` value. The
call also reports region escapes through arguments 22/23; the source-probe call
at `elisac_source_probes.elisa:285` still reports the same argument pair escaping
`semantic_gate`. Other visible diagnostics include the inferred-region-to-table
escape at `semantic_api.elisa:866` and argument-2 local-storage escapes at
107, 871, 889, and 994. The exact messages were sent to the API and
incremental-compilation owners. No counted-fill IR or assembly was emitted.

## 2026-10-19 source-stable semantic recheck and Stage0 artifact exclusion

I ran the current driver through the qualified Core Stage0 compiler's semantic
emit using live source tree SHA-256
`1aa2424c41e20e4124c7b1dc3b14fd65c9376bb5fc40202ed350e007d3ae30a1` and recipe
`f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`. The
semantic-only compile exited 1; its 9.1 MiB log is
`/private/tmp/elisa-semantic-live-20261019.log` (SHA-256
`7d521d33f3e5a894f31846c889b664619fa356bd71fc63895afa958ca7828665`). The
wrong mutable-reference diagnostic at `semantic_api.elisa:895` from the older
snapshot is gone, but argument-22/23 lifetime escapes remain there and at
`elisac_source_probes.elisa:285`; other API lifetime findings remain at lines
866, 871, 889, and 994. No Stage1 product or counted-fill IR/assembly was
produced.

A standalone `-emit llvm -O3` compile of the fixture produced
`/private/tmp/elisa-counted-fill-go-stage0-baseline.ll`, SHA-256
`ab10a37f0bcf38943ac54f8be406167ecea544679ba9509b084b3a32661e6868`. This
artifact came from the Go Core Stage0 compiler, which does not implement the
Elisa-source `FastPushCursor` emitter. It repeats the old Stage0 shape with a
capacity branch per push and is not evidence about FastPush. Current Stage1 IR
and assembly remain unverified; the next valid comparison requires a Stage1
product built from one frozen source tree.

## 2026-10-19 semantic recheck after proof-gate edits

The follow-up semantic-only compile used the next stable tree SHA-256
`dced0b50cb64ce489fa4815bb3c00362bb733e4b586380ebbee96a5fa8f2cc4c` with
unchanged recipe `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`.
It ran with qualified Core Stage0 `3bf03a3b901060890935e4c664adfa96a4ff8b71cb1b8884315a23b95de37f1e`,
exited 1, and emitted no Stage1 object. The 9.1 MiB log is
`/private/tmp/elisa-semantic-live-dced0b50.log` (SHA-256
`4def9e1b0083f5c9725560a481c33c6a705e0fc1253f9552a30a14a81a0523c6`). The
filtered diagnostic tally fell from 69 on tree `1aa2424c…` to 65; the EASM
entry-invariant and two iterator-alias failures were reduced, while three
`easm_compose_span` postconditions and two iterator postconditions remain.
The semantic API lifetime errors are unchanged at lines 866, 895 (arguments
22/23), 107, 871, 889, and 994; source probes still reports arguments 22/23 at
line 285. No counted-fill IR or assembly was produced, so the FastPush machine
code comparison remains pending. The interactive shell had no
`ELISA_DISABLE_MEMORY_*` variables set, so the default memory speed and reserve
policies were enabled for the attempted source build; the wrapper does not record
this environment in its manifest, so future counted-fill artifacts should record
these toggles explicitly.

## Cached Stage1 binary inventory

I checked every `bin/elisac-stage1.provenance.json` under `build/`. The most
recent cached product is SHA-256 `5888942e…`, built from source tree `e6a3906e…`;
its saved `codegen_container_ops.elisa` does not contain `FastPushCursor`. Several
other snapshots do contain the FastPush source, but their provenance records all
point to product SHA-256 `26aa2625…` and source revision `f7b6c4a…` from the older
compiler. The remaining cached products also have non-FastPush emitter source.
No cached product is built from the live FastPush implementation, so none can
generate authoritative current FastPush IR in place of a successful seed.

## LLVM C API probe for cheap machine-instruction hoisting

I tested whether the historical `llc --hoist-cheap-insts` improvement can be
requested through the C API used by Elisa. A standalone LLVM 23.1.3 driver calls
`LLVMParseCommandLineOptions` with `--hoist-cheap-insts` before creating the
target machine and emitting the exact same optimized `.extend` IR to Apple M5
assembly. The default assembly keeps `dup.2d v4, x20` in the fill-loop block;
with the option, the equivalent `dup.2d v1, x20` is emitted in the preheader
and disappears from the loop body. This confirms the option is reachable through
the C API as an experiment, but it does not test adding this option to Elisa's
existing parser call, current Stage1, or the FastPush fixture. The live
`codegen_target_machine.elisa` already parses `-unroll-threshold-aggressive=600`
once in its O3 path, so the C API mechanism is present; adding the hoist option
to that invocation would not require a new binding. The C API header explicitly
warns that option interpretation is not stable across LLVM versions, and this
process-global flag needs broader spill and runtime checks before use. The
installed `llvm-c/TargetMachine.h` exposes target-machine settings such as CPU,
features, optimization level, ISel, and outlining, but no per-machine LICM
setting; the tested route is therefore a global LLVM command-line option rather
than a stable per-module control. Parsing the option after
`LLVMCreateTargetMachine` but before `LLVMTargetMachineEmitToFile` produced the
same hoisted assembly byte-for-byte, so target-machine construction does not
need to change for an A/B hook in Elisa's optimization/emission path.
Because the flag is process-global, installing it only on the first O3 module
would make later O1/O2 output depend on module order. The live backend now parses
the options once before the first optimized module instead, making the opt-in
consistent across mixed-level module order: set
`ELISA_LLVM_HOIST_CHEAP_INSTS=1` before starting the compiler. It remains
disabled by default. The integration still needs same-process O1→O3→O1 and
O2→O3→O2 IR/assembly, spill, and retired-instruction checks; no current Stage1
build was available to validate the changed call path. The existing
`cross_language.sh` runner preserves this variable in its compiler child
environment and includes it in environment provenance hashes, so it can be used
for a recorded future A/B without changing the runner's environment filtering.

Probe source: `/private/tmp/llvm_c_api_hoist_probe.c` (SHA-256
`9dc3266952e9fcc3d888147d4eb1a21ddea67b8076575b6106a7f18daaae6cc6`). Input
IR: `build/ir-probes/current-stage0-vs-zig-rust-counted-fill-20261013/current-stage0-extend-fill.O3.ll`
(SHA-256 `af08bc17042bdeda645e0819132fbf23a44c0a492218cb974c3c9736eeb50d11`).
Default and hoisted outputs are `/private/tmp/llvm_c_api_default.s` (SHA-256
`4537fd8ac5a2a3a49050b6fade3130457d53840d005437f1c3dd4d7622842242`) and
`/private/tmp/llvm_c_api_hoist.s` (SHA-256
`7dfeab393b9048dc37e6f30a8af701f9f560ae45032100908ee473a2a0cbadb8`). The
late-parse variant is `/private/tmp/llvm_c_api_hoist_probe_late.c` (SHA-256
`feb786c971c8c7cdf4b70b6ed46985bf9e5d8fc0a9d26cb1d5016e59762e7340`); its
default and hoisted output hashes match those above.

## Stage1 hook validation attempt

I ran `scripts/elisac_stage1.sh --seed` with the qualified Core Stage0 bootstrap
`c8010a364e5b075a234b6f0e2e085053e3de2d4cad4322b5190569f20d513d04` at `-O2`
against source tree `fbf86f4e705060b46955d0e89fecaa28ab00753015524c885d48f1b7481a724b`
(stat fingerprint `846a278595c856ffd531c4c8a69d734b25c4e07aae188c59b677a7fc32ae5576`,
recipe `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`).
Before and after source fingerprints matched. The bootstrap exited 1 without
producing an object or Stage1 product; the remaining visible blockers included
`semantic_api.elisa:895` region/type mismatches and the source-probe call at
`elisac_source_probes.elisa:285` with an incorrect generic-argument count and
region escapes. This means the `ELISA_LLVM_HOIST_CHEAP_INSTS` backend hook has
not yet been compiled or exercised through Elisa. A small subsequent edit
replaced a `usize` to `i32` count conversion in that hook with an explicit
argument count, so the live tree now needs a fresh source-pinned validation.

## 2026-10-19 stable semantic gate after resolver-region edits

I ran the qualified Core Stage0 compiler (`c8010a364e5b075a234b6f0e2e085053e3de2d4cad4322b5190569f20d513d04`)
with `-emit semantic -O2 src/driver/elisac.elisa` against frozen input map
source tree `bc0303e7d33196376df739e0416472d74762cc77e089e379943deb61520ea4b9`
and recipe `f4cf2fb863d549b4e5e7d8d0182295b7bf51dca565d284a89550f2836f70a67e`.
The before/after provenance manifests match. It exited 1 after 205 seconds with
123 non-warning diagnostic records; 58 are in `semantic_api.elisa`, 12 in
`easm_compose_text.elisa`, eight in `codegen_declare.elisa`, and six in
`easm_parse.elisa`. The API diagnostics include the destination-table and
session/context borrow-region mismatch at line 895, plus source-backed values
being passed through function-local storage. The backend still reports
`StructTable`/`GenericTable` lifetime escapes through emission helpers. The
mutable `argv_count` correction in `codegen_target_machine.elisa` is included in
this snapshot and no longer appears as a diagnostic. This was a semantic-only
check: it emitted no Stage1 object, LLVM IR, or assembly, so current FastPush
performance remains unverified. Exact log and manifests are under
`/private/tmp/elisa-semantic-live-bc0303e7/`.

## 2026-10-19 semantic gate after the lookup-borrow mapping correction

The next source-pinned semantic-only run used tree SHA-256
`8eeeaeef8eb983e8e61d18ebd9e5d7daaae220bed8297a70e6325645066fd3b3` and the
same recipe hash. Before/after manifests match. It exited 1 with 122
non-warning diagnostic records and no object or product; exact log and manifests
are under `/private/tmp/elisa-semantic-live-8eeeaeef/`. The `session_borrow` /
`request_borrow` generic mapping removed the argument-22/23 borrow-region errors
at `semantic_api.elisa:895`. The remaining argument-2 error says the local is
stack-backed even with an explicit `@semantic_table` annotation and `&table`,
so the next fix likely needs a region-owned slot for the `SymbolTable`. The run
briefly overlapped a parser race compile at startup; do not use its wall time as
a benchmark. No current Stage1 LLVM IR or assembly was emitted.

The 122 records classify as 53 function-local reference escapes, 29 call-based
region-value escapes plus one fresh-container region escape, two session-region
conflicts, one mutable-table argument mismatch, one invalid named-region
annotation, 26 loop-invariant failures, eight ensure failures, and one
unproved decreases measure. The EASM loop and ensure obligations are separate
from the backend `StructTable`/`GenericTable` lifetime group; fixing one category
will not by itself qualify an object build.
