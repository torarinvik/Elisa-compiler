# Safety plan: boundaries, backend, and verification (§I–§N)

## I. Concurrency and asynchronous boundaries

**S17 — data-race-free safe concurrency.** Start with `check_thread_shareability.elisa`, `check_thread_transfer_provenance.elisa`, `elisacore_runtime_concurrency.elisa`, and `elisacore_runtime_parallel.elisa`.

- [ ] Specify the source memory model: conflicting non-atomic accesses require happens-before or exclusive ownership; logical races and deadlocks are separate concerns.
- [ ] Define structural “may transfer” and “may share” properties (names/syntax to be chosen). Include nested fields, references, owned regions, allocators, closures, function environments, and foreign handles.
- [ ] A `static` lifetime alone does not imply thread-safe mutation. Shared mutable globals require synchronization or explicitly unsafe access.
- [ ] For unscoped threads require owned transferable or adequately long-lived shareable captures. For scoped threads tie every task's lifetime to a guaranteed join before borrowed storage/regions are destroyed.
- [ ] Account for all scope exits, errors, panics, cancellation, and spawn failures in joining and capture cleanup. A failed spawn must leave ownership in a specified valid place.
- [ ] Forbid detached workers retaining stack/region borrows. Design cancellation cooperatively or otherwise prove resources cannot be freed while code still runs.
- [ ] Implement lock/borrow guards whose live range protects access; document poisoning and recovery after failure. Returning a reference past a guard is rejected.
- [ ] Audit atomic widths/alignment, legal memory orders, compare-exchange success/failure order pairs, and target support. Unsupported atomics must lower through a correct runtime or reject.
- [ ] Audit work queues, pools, once initialization, TLS, callback threads, region ownership transfer, and Windows fallback code. Avoid introducing lock-free reclamation without a complete reclamation protocol.
- [x] Serialize the arena runtime's cross-arena cache and reclaim-hint metadata with acquire/release atomics on POSIX and Windows; keep the cache lock non-reentrant and outside arena ownership operations. The native-host stress smoke, lifecycle smoke, and allocation-overflow smoke pass on Stage0/Stage1. This does not establish race freedom for same-arena sharing, other runtime globals, foreign callbacks, or targets whose thread support is not yet classified.
- [ ] If reference counting is introduced/used, check count overflow and atomic ownership transitions; prevent safe underflow/double destruction and classify cycles as retention issues.
- [ ] Run race instrumentation where supported, plus deterministic scheduler/state-space tests for small synchronization scenarios; timing-based stress alone is insufficient.

**Acceptance:** safe APIs cannot construct a data race or outlive scoped resources. Thread result/capture transfer preserves exactly-once ownership. Unsupported targets/features are explicitly classified.

## J. FFI, bindings, serialization, and target boundaries

### J.1 Native ABI and safe foreign wrappers

**S18 — validated native boundaries.**

- [ ] Inventory every `extern` and classify native C ABI, Elisa interface ABI, runtime primitive, generated bridge, callback, and platform-specific declaration.
- [ ] Specify argument/result layouts, alignments, enum/optional/error representations, hidden region parameters, calling convention, varargs promotions, and ownership on success/failure.
- [ ] Use target C types/widths; preserve the documented distinction between Elisa `int` and C `int`, and between Windows and POSIX `long`.
- [ ] Separate raw pointers from safe references. Import pointer+length only through a contract guaranteeing accessible initialized storage and lifetime; numeric range checks cannot verify arbitrary native pointer provenance.
- [ ] Wrap foreign APIs with validated lengths, nullable results, buffer ownership, deallocator identity, and lifetime retention. Copy transient data when retention cannot be proved.
- [ ] Export safe ABI adapters that validate tags/ranges/lengths and convert raw representations before constructing internal safe values.
- [ ] Define callback environment rooting, invocation multiplicity, thread affinity, retention, cancellation/unregistration, and reentrancy.
- [ ] Define panic/error translation at ABI boundaries and prohibit unsupported unwinding/longjmp across Elisa frames.
- [ ] Compare generated headers and ABI probes with a C harness for each supported target; test structs by value, packed layout, callbacks, function pointers, varargs, and negative returns.
- [ ] Treat malicious foreign code as outside the safe guarantee. For untrusted native extensions, use process/sandbox isolation instead of claiming local type checks contain them.

**Acceptance:** every safe foreign wrapper has an explicit ownership/lifetime contract and tests for invalid boundary inputs it can meaningfully validate; no ABI layout assumption comes from the compiler host.

### J.2 Python extension generation

**S19 — CPython boundary ownership and failure paths.** Audit `src/driver/pymodule/*.elisa`, `src/driver/pymodule/shared_object.elisa`, and `scripts/pymodule_runtime_fallback.c`.

- [ ] Specify borrowed/new/stolen Python reference ownership for each API call and converter; carry one cleanup record per initialized object.
- [ ] Release partially constructed lists/dicts/sets/tuples and nested aggregate conversions correctly when conversion/allocation fails at any element.
- [ ] Root Python-owned buffers/objects while Elisa retains them, or copy into Elisa ownership. Borrowed buffer pointers may not outlive exporter validity.
- [ ] Validate integer widths, negative sizes, nullable values, enum/error tags, recursion depth, cycles, Unicode/bytes policy, and all nested container shapes.
- [ ] Handle reentrant Python conversion/comparison/hash callbacks that execute arbitrary user code while internal references are live.
- [ ] Respect interpreter/thread requirements for every reference/API operation; detect the actual supported interpreter model, including any supported free-threaded build, instead of assuming a lock is always held.
- [ ] Define subinterpreter/module teardown and callback lifetime support; reject unsupported retention patterns explicitly.
- [ ] Ensure manifests/stubs describe the actual generated ABI and error behavior; unsupported conversion shapes hard-fail module generation.

**Acceptance:** allocation/conversion failure injection, nested containers, callback reentry, interpreter teardown, and buffer-lifetime tests show correct ownership with no leaked references or stale pointers. Cover only explicitly supported Python versions/build modes in the release claim.

### J.3 WebAssembly and host integration

**S20 — per-object Wasm safety and host view lifetime.** Audit Wasm emitters/scripts, `wasm_component_runtime.elisa`, and `docs/interop/wasm.md`.

- [ ] Validate object-local extents in addition to Wasm linear-memory limits; one allocation must not access a neighboring allocation within linear memory.
- [ ] Use target pointer widths and checked pointer/length arithmetic, including i64/BigInt boundaries and host Number exactness limits.
- [ ] Refresh JavaScript typed-array views after memory growth; do not retain detached/stale views across calls that may grow memory.
- [ ] Define import/export buffer ownership, pin/copy policy, host reentrancy, handle lifetime, and asynchronous retention. A host promise cannot retain an ephemeral pointer unless ownership is explicitly transferred.
- [ ] Keep host and Elisa allocators coordinated without overlapping allocation domains; validate import implementations against required contracts.
- [ ] Specify error/trap translation and instance state after failure; do not continue using partially initialized runtime state.
- [ ] Test zero/maximum memory, grow failure, pointer truncation, malformed pointer-length pairs, JS callbacks into Elisa, and view refresh.
- [ ] Gate threads/shared memory, component adapters, and additional Wasm memory models separately until fully supported.

**Acceptance:** host wrappers preserve lifetime/ownership and object bounds under growth and reentry; engine-level validation alone is not accepted as memory-safety evidence.

### J.4 Input data, decoding, and resource budgets

**S21 — safe parsing/serialization APIs.**

- [ ] Audit `decode.elisa`, JSON/file/string runtime paths, and packed decoding for bounds, checked lengths, integer overflow, recursion limits, and invalid encodings.
- [ ] Never deserialize raw references, owners, capabilities, or handles from bytes as already-valid live objects.
- [ ] Construct aggregate values transactionally; invalid tags or partially decoded payloads remain internal invalid state until validation completes.
- [ ] Define malformed input errors, short reads/writes, embedded NULs, partial UTF sequences, and IO interruption behavior.
- [ ] Add explicit configurable budgets for adversarial lengths/nesting/work where denial of service matters; report budget exhaustion separately from memory corruption or parse failure.

**Acceptance:** arbitrary input bytes cause a defined error/value or documented resource-limit failure, never an out-of-bounds access or invalid live value.

## K. Backend correctness and verified optimization

### K.1 Lowering consumes validated semantics

**S22 — correct LLVM/native/Wasm lowering.**

- [ ] Lower typed operations with complete types, layouts, value categories, ownership, and effect metadata; eliminate backend guesses based on token shape or bare function name.
- [ ] Define one target-layout service for size/alignment, pointer width, address spaces, aggregate ABI, endian-dependent packing, and hidden parameters.
- [ ] Verify every function and module before and after optimization. A verifier failure is a compiler error and prevents output publication.
- [ ] Audit LLVM promises individually: `inbounds`, `nsw`, `nuw`, `exact`, `nonnull`, `noundef`, `dereferenceable`, alignment, `noalias`, alias scopes, range metadata, memory effects, and fast-math flags.
- [ ] Emit a promise only when its precise semantic requirements are proven for the actual operation and lifetime. Omitting a promise is the safe fallback.
- [ ] Prevent poison/undef from uninitialized storage, inactive union payloads, invalid arithmetic, or invalid casts from becoming an observable safe value. Zero-fill/freeze is not a substitute for establishing source-level initialization and validity.
- [ ] Preserve evaluation order and single evaluation of receivers, arguments, indices, compound assignment targets, defaults, and pattern subjects.
- [ ] Ensure guarded operations are control-dependent on the correct checks and that metadata does not permit the optimizer to assume failing inputs impossible prematurely.
- [ ] Audit return ABI and hidden region/effect/error slots through ordinary calls, indirect calls, generics, methods, adapters, tail returns, and exports.
- [ ] Verify debug/tracing instrumentation does not retain short-lived references, change hidden ABI, introduce races, or access objects after drop.
- [ ] Build independent runtime-result tests at `-O0`, `-O1`, `-O2`, `-O3` where supported; classify rejected levels explicitly. Add LTO only if supported and tested.
- [ ] Exercise arm64, x86_64, wasm32, and supported Windows ABIs. Compilation-only coverage is not equivalent to executing safety tests.

**Acceptance:** generated programs agree with the semantic oracle for defined behavior across the supported matrix; each metadata family has adversarial counterexamples and positive cases; verifier errors cannot become a successful build.

### K.2 Alias and allocation optimizations

**S23 — proof-preserving memory optimizations.**

- [ ] Make `codegen_disjoint_proof.elisa` and alias metadata consumers use canonical place/provenance facts rather than a separate weaker alias model.
- [ ] Distinguish aliasing of a container header from aliasing of its backing elements. A fresh header may share backing storage.
- [ ] Account for returned/forwarded aliases, clones with nested references, function fields, callbacks, global aliases, interior mutability, and generic instantiations.
- [ ] Scope alias metadata to the actual validated dynamic loan lifetime; prevent scope reuse across recursive/reentrant calls and reset epochs.
- [ ] Extend scratch lifetime summaries only when nonescape, no invalidating calls, cleanup order, and region ownership are proven; unknown calls retain prior allocation behavior.
- [ ] Validate region reuse, stack promotion, scalar replacement, copy elimination, and move elision against address observability, destructor order, and borrows.
- [ ] Test optimization on/off against the same valid-program corpus; use canary/lifetime instrumentation on invalid cases that should reject or trap.
- [ ] Measure performance only after correctness gates pass. An optimization with incomplete proof stays disabled for that case, not “temporarily safe” by convention.

**Acceptance:** enabling `-fnoalias` or memory optimizations cannot change defined observable behavior, and missing analysis precision only costs performance.

### K.3 Assembly, machine templates, and guest/host provenance

**S24 — EASM safety boundary.** Begin with `easm_verify_memory.elisa`, `easm_verify_provenance.elisa`, `easm_verify_function.elisa`, and existing enforcement/lockstep scripts.

- [ ] Define whether a machine fragment is verified-safe or an explicit unsafe implementation. Never infer safety from successful assembly or symbolic equivalence alone.
- [ ] Track object extent, lifetime, provenance, alignment, read/write authority, and guest-versus-host address space through registers, spills, loads, stores, joins, and calls.
- [ ] Verify indirect branch/call targets, stack/frame bounds, stack alignment, clobbers, callee-save preservation, calling convention, and return value validity.
- [ ] Verify template substitutions cannot change operand class, instruction effects, memory width, or branch structure beyond the verified template contract.
- [ ] Reject unsupported opcodes, ambiguous encodings, unknown effects, unverified relocations, and unresolved verification conditions on the safe path.
- [ ] Ensure symbolic lockstep uses a faithful machine model for flags, overflow, memory, and ambient effects. Equivalence to an unsafe program does not establish safety.
- [ ] Bind certificates/results to exact machine bytes, target ISA/features, relocations/template inputs, verifier version, and assumptions.
- [ ] Keep concrete execution, property-based enforcement tests, and symbolic checks independent enough to expose shared modeling mistakes.

**Acceptance:** no EASM/template/project path can label unverified machine code safe; every accepted safe memory operation satisfies the same memory invariants as ordinary Elisa lowering.

### K.4 Automatic manual memory management — the compiler as memory planner

**S29 — sound, explainable, better-than-hand automatic placement, freeing, and reuse.**

**Goal.** Safe Elisa code should not need to choose storage by hand. The compiler places each allocation, frees it, and reuses its storage. Two things are ruled out:

- **Runtime cost:** no tracing collector, no reference counts, no runtime ownership checks on the fast path.
- **Unsoundness:** a placement that lets a value outlive its storage.

The yardstick is a register allocator. It beats hand-written assembly because it sees every use and never gets tired, not because it takes risks. Explicit `@r` regions remain as an override and as an interface contract. They are never required for correctness.

**The placement invariant (normative).** A value is never placed in storage that is freed before the value's last use.

- If the compiler cannot prove how long a value lives, it uses the **longest-lived storage it has available**, or declines loudly.
- Imprecision may cost speed. It may never cost soundness.
- Every placement decision site must fail in the long-lived direction on an unknown AST case, a missing summary, an unresolved name, a depth bound, or an unrecognized callee.

A `_:` catch-all that returns "does not escape" or "stack/scratch is fine" is a defect by definition.

**Placement ladder, cheapest first.** A value may move down the ladder only with a proof that it does not outlive the chosen storage. Moving up is always sound.

| Rung | Storage | Freed at | Current stage1 decision site |
|---|---|---|---|
| 0 | Register / SSA scalar (scalar replacement) | last use | LLVM, after the frontend proves no address is observed |
| 1 | Entry-block stack | function return | `codegen_memory_speed.elisa` `memory_emit_buffer`, `memory_buffer_bound` (≤256 `i64`, one per function) |
| 2 | Loop scratch region | reset every iteration | `codegen_loop_regions.elisa` `loop_scratch_candidate`, `scratch_summarize_declarations`; memory-speed helper inlining |
| 3 | Function auto-region | function return | `codegen_auto_region.elisa` `auto_region_function_needs_arena` and friends |
| 4 | Caller arena (hidden ABI parameter) | caller's region | `codegen_abi_regions.elisa` `signature_needs_arena`, `value_type_returns_caller_region`; `codegen_region_forwarding.elisa` `register_region_abi_facts` |
| 5 | Growth target of an existing owner | the owner's region | `codegen_growth_arena.elisa` `growth_arena_for`, `growth_root_name`, `call_site_arena` |
| 6 | Explicit `@r` / process lifetime | region scope / exit | programmer or runtime |

Capacity inference (`reserve` synthesis) is not a rung. It still must never make a buffer observable at a size or address that a later use cannot tolerate.

**Why this is a safety package, not an optimization footnote.**

- **The 2026-09-26 audit.** Adversarial differential probes found four use-after-frees in this automation layer (evidence ledger: commit `03d64618`). Each one produced a *plausible wrong exit code*, not a crash. Self-hosting and every existing gate were green.
- **Proofs are syntactic and per-site.** Every site on the ladder carries its own proof. Each proof covers the shapes its author thought of, and a missed shape falls through to "no escape".
- **Name-keyed fact tables.** `region_fact_name_bucket` in `codegen_region_forwarding.elisa` and `growth_root_name` both key facts by name. Name-keyed facts are the same design limitation §B identifies for the checkers.

Checker work (S04–S08) does not cover these sites. The backend consumes no checker facts when it places a value.

**Steps.**

- [x] **Restore the invariant at the four measured sites (2026-09-26, `03d64618`):**
  - transitive region ownership of return types (Optional/ErrorUnion/array/tuple/struct fields; fails closed past depth 32);
  - value-block tail escape blocks stack promotion;
  - `&x`/`move x` growth roots;
  - non-parameter ref locals grow in the outermost arena;
  - `__drop__` structs are affine.

  Gate: `test/parity/regions_and_memory/automatic_memory/amm_placement_soundness_smoke.sh`. It checks values against stage0 at `-O0` and `-O2`, and the pre-fix binary fails 9 checks.
- [ ] **Placement-site inventory and fail-direction audit.** For every function in the six files above:
  - record what it decides, what proof it relies on, and which way it fails on each unknown input;
  - turn every fail-open branch into fail-closed, with a value-checking regression that fails before the change.

  Priorities:
  - the name-keyed forwarding buckets (shadowing, same-named params and locals across nested functions or lambdas);
  - `auto_region_*` catch-all arms;
  - loop-scratch reset when a scalar summary misses a call that retains its argument;
  - helper inlining whose helper-local names collide in nested scopes.
- [ ] **Placement on/off differential oracle (stage0-independent).** Compile every executable corpus program with each automation stage enabled and then disabled. The existing switches are `ELISA_DISABLE_MEMORY_SPEED`, `_HELPER`, `_RESERVE` and `_STACK`. Add equivalent switches for loop scratch, auto-region and caller-arena narrowing where missing.
  - Compare exit codes and output at `-O0` and `-O2`, and under the existing `munmap`→`mprotect` arena poisoning where available.
  - Any disagreement is a placement bug by definition. This needs no stage0 and covers stage1-only features.
- [ ] **Adversarial escape generator.** Write a small generator that plants one escape route into a placement-eligible allocation. Routes:
  - return; tail expression; optional/error/tuple/struct wrapper; field store;
  - container push; closure capture; `&`/`move`/ref-local alias;
  - callee that retains its argument; loop-carried alias.

  Run each generated program through the on/off oracle. The four 2026-09-26 bugs are exactly this shape; hand-picked fixtures found them in minutes.
- [ ] **Migrate placement onto the shared facts (depends on S02/S03).** Each rung's eligibility becomes a query against the shared place/loan/origin facts: "no reaching use after the storage's free point." Delete the per-site syntactic proofs one rung at a time. Before each deletion, compare decisions obligation by obligation (the same discipline as checker migration in §D.2). Unknown call ⇒ the S03 conservative summary ⇒ the value stays at its current rung.
- [ ] **Interprocedural escape summaries.** Per function, record which parameters are only read, which escape into the return value, and which escape into longer-lived storage (global, field of a parameter, container parameter, closure). The summary lets a caller keep an argument on a lower rung without inlining. It replaces "unknown call ⇒ decline" in the memory-speed proofs. Key summaries on the S01 identities, never on names.
- [ ] **Placement solver.** Assign each allocation site the lowest rung whose free point comes after every reaching use. The current optimizations become solver cases, and the fail-closed default becomes the solver's default. Keep the solver's output deterministic and independent of declaration order (the §D.3 acceptance tests apply).
- [ ] **Freeing and reuse** — the "better than hand" part. With explicit lifetimes:
  - reset or free early inside long functions;
  - reuse a dead buffer's capacity for the next compatible allocation (the compiler-level form of a free list);
  - hoist loop allocations to one reserved buffer reset per iteration;
  - elide copies whose source dies at the copy;
  - cache arena chunks across calls to kill the `munmap` hot path: about 33% of self-host syscall time was measured there. The implementation exists and is blocked on a vendoring policy decision that belongs to the owner.

  Every reuse needs the same proof as a rung move: the old value's last use precedes the new value's first write.
- [ ] **Explanation.** `ELISA_EXPLAIN_MEMORY=1` reports, for every allocation site:
  - the chosen rung;
  - the fact that blocked the next rung down (for example "escapes via return at L42", "unknown callee `f`", "name not resolved");
  - any reuse applied.

  Automatic placement is only trustworthy if a person can audit it. The same report doubles as the regression artifact for decision drift.
- [ ] **Measurement against hand-written baselines.** Define a corpus:
  - the self-hosted compiler itself;
  - the breadth programs;
  - a set of paired programs with hand-written `@r`/`reserve`/stack code.

  Track allocation calls, bytes requested, peak RSS, arena chunk syscalls and wall time for each. "Better than hand" is a measured claim per corpus program. Record the numbers only after the soundness gates pass, and never trade a gate for a number.

**Acceptance:**

- The placement on/off differential and the adversarial generator find no disagreement across the executable corpus at `-O0`/`-O2`.
- Every placement site answers from the shared facts or fails closed. Grep finds no name-keyed placement fact.
- `ELISA_EXPLAIN_MEMORY` justifies every non-default placement.
- Automatic placement matches or beats the hand-written baselines on the measured corpus.
- Explicit `@r` stays available but is not needed for any safe program to be correct.

## L. Compiler robustness and production artifact integrity

### L.1 The compiler itself handles hostile input safely

**S25 — harden the self-hosted compiler.**

- [ ] Audit lexer/parser/source-map buffers, diagnostic message storage, intern tables, recursive traversals, include expansion, and scratch regions for dangling views and out-of-range indexing.
- [ ] Own diagnostic strings for at least the diagnostic/report lifetime; do not retain sviews into temporary formatting arrays or reset parser arenas.
- [ ] Define behavior for malformed Unicode, extreme numeric literals, truncated tokens, deeply nested syntax/types, include cycles, cyclic aliases, recursive instantiation, and huge generated declarations.
- [ ] Enforce deterministic resource limits for recursion, generic expansion, symbolic solving, input size, and diagnostics; report exhaustion as failure rather than continuing with incomplete facts.
- [ ] Fuzz lexer/parser/semantic/IR/interface inputs using `test/breadth/malformed_input_fuzz.py` as an existing starting point; minimize all crashes, hangs, and successful malformed-code emissions.
- [ ] Validate imported interfaces, caches, and serialized IR as untrusted structured input. Check lengths, IDs, cross references, versions, and invariant completeness.
- [ ] Ensure reporting/formatter/LSP-style tools do not execute source programs or pass malformed semantic state to executable emitters.
- [ ] Audit driver subprocess invocation, paths, response files, and output handling: no shell interpolation of source-controlled arguments; reject confused paths and invalid output locations cleanly.
- [ ] Use unique per-run temporary artifacts and atomic publication. A failed build must not leave a stale object under a path that appears freshly successful.
- [ ] Test concurrent builds and interrupted writes; caches/results cannot mix targets, modules, compiler versions, or partial outputs.

**Acceptance:** hostile input produces bounded, actionable diagnostics or an explicit resource-limit error; it never produces an apparently valid unsafe artifact. Compiler crashes remain failures, not expected diagnostic outcomes.

### L.2 Mandatory gate and complete artifacts

**S26 — fail closed at every executable entry point.**

- [ ] Enumerate binary, wrapper, project, native object, archive, Wasm, Python module, EASM, and serialized IR entry points; require the same mandatory semantic/safety pipeline.
- [ ] Remove production access to `ELISA_STAGE1_NO_SEMANTIC_GATE` or confine it to an explicitly unsafe development mode whose artifacts cannot be mistaken for safe output. Propagate that status through dependencies/linking.
- [ ] Separate strict proof requirements from mandatory safety. `-permissive` may relax optional proof/lint obligations only while retaining necessary runtime checks and borrow/ownership restrictions.
- [ ] Replace warning-only omission of required source bodies with a build failure. Define completeness relative to requested compilation semantics: missing public/exported/reachable bodies fail; only explicitly specified dead-code elimination may remove supported unreachable bodies.
- [ ] Treat generic/runtime-supplied declarations separately from declined source definitions; a name collision must not silently substitute an unrelated runtime body.
- [ ] Make unsupported lowering, invalid IR, missing required runtime symbols, incomplete ABI adapter generation, and failed verification fatal before artifact publication.
- [ ] Include compiler/runtime/spec/target/safety-profile identity in a build manifest. Safe consumers reject incompatible summaries and clearly classify unsafe dependencies.
- [ ] Allow report-only modes to describe incomplete analysis with structured status; do not reuse their partial state as a safety certificate.

**Acceptance:** bypass/decline probes through every entry point produce explicit failure or visibly unsafe development artifacts; no ordinary successful build omits required checked code or relies on stale output.

## M. Verification program independent of parity

**S27 — executable safety specification, testing, and CI.**

### M.1 Test layers and distinct evidence

1. **Specification examples:** compile-pass, compile-fail, and defined-runtime-failure tests with an expected language reason, not just stage0 output. Each negative case has a positive twin differing in the relevant safety property.
2. **Analysis unit/property tests:** overlap symmetry, join associativity/commutativity/idempotence, monotone transfer functions, fixed-point convergence, substitution preservation, cleanup scheduling, and target arithmetic edges. Test semantic properties rather than duplicating implementation expressions.
3. **Small reference execution model:** an interpreter for the typed safety IR tracks allocation IDs, region epochs, initialized bytes/fields, active tags, owners, loans, and logical thread events. Reads/writes require explicit validity. Keep it simpler and independently implemented enough to catch compiler mistakes.
4. **Generated program tests:** generate both valid and intentionally invalid typed programs, including combinations of features. Compare model expectations with compiler acceptance, runtime outcome, and observable cleanup traces.
5. **Differential/metamorphic tests:** stage0/stage1, optimized/unoptimized, backend-to-backend, declaration reorder, alpha-renaming, function extraction/inlining, and equivalent control flow. A mismatch is investigated; agreement is not proof.
6. **Runtime instrumentation:** ASan/UBSan and race/leak checks where actually supported; guard pages/canaries, poison-on-reset, allocation failure/forced relocation, and instrumented region/handle checking fill custom allocator gaps.
7. **Boundary harnesses:** C ABI probes, Python conversion/failure/refcount tests, Wasm host growth/reentry tests, and EASM concrete/model comparisons.
8. **Bootstrap and release:** fresh source-built compiler/runtime, full parity, self-host fixpoint, runtime self-host, target execution matrix, and recorded provenance.

Instrument generated Elisa code and runtime objects, not just the final link command. Establish sanitizer-capable LLVM lowering/passes or an equivalent validated instrumentation path first; do not claim that adding a linker flag instruments already emitted objects. Arena suballocations require per-object poisoning/guards or a model: an arena-wide allocation can hide intra-arena corruption from ordinary ASan.

### M.2 Required interaction matrix

Use pairwise coverage across the axes below, plus explicit three-way/adversarial cases for high-risk combinations. Exhaustive coverage of all arbitrary programs is impossible; label the measured corpus honestly.

| Axis | Required representatives |
|---|---|
| Value form | scalar, reference, fixed array, darray, view, nested struct/tuple, optional, enum, error union, closure, packed handle |
| Ownership | copy, move, clone, partial move, partial initialization, rebind, overwrite, drop |
| Storage | stack, temporary, inferred/explicit region, heap, pool, static/global, foreign buffer |
| Control | straight line, if/match join, loop/backedge, break/continue, early/tail return, try/catch, defer |
| Call | direct, method, recursive, generic, protocol/default, indirect, effect clone, callback, extern |
| Invalidation | resize, reserve, rehash, erase, reset, free, rollback, recycle, compaction, owner transfer |
| Observation | read, write, slice, iterator, returned borrow, stored borrow, captured borrow, thread transfer |
| Execution | optimization levels, alias optimization on/off, trace/debug, native targets, Wasm, Python boundary |
| Failure | OOM, invalid index/tag, overflow, solver unknown, callback error, spawn failure, malformed import |

Priority interaction cases include aggregate escape + conditional result + error propagation; region reset + defer + early return; borrow + container growth + callback; generic clone + region forwarding + separate compilation; partial construction + OOM + custom destructor; thread capture + scope failure + allocator affinity.

### M.3 Concrete regression backlog

The entries below identify tests to add unless an existing fixture is named explicitly. `test/repro/error_handling/catch_qualified_families/catch_multi_family_payload.elisa` now has focused coverage in `multi_family_payload_catch_smoke.sh`; the dated composite and ABI records define its measured scope. Place remaining cases under the current fixture/parity conventions or a new `test/safety/` harness integrated into `run_all.sh`.

| Proposed case | Failure being guarded | Expected safe result |
|---|---|---|
| `grant_does_not_authorize_alias` | Unrelated effect grant suppresses exclusive-loan conflict. | Reject conflict; allow disjoint twin. |
| `grant_does_not_authorize_raw_access` | Ordinary capability hides raw dereference/unchecked index. | Reject missing unsafe authority. |
| `extern_error_family_catch` | An extern is recognized as fallible, but its error-family row is absent when lowering ABI/catch dispatch. | Preserve family metadata and compile fieldless and payload catch paths on Stage0/Stage1; fieldless and selected payload/composite cases now have focused coverage, including arm64 direct-register and sret C stubs. Indirect calls, contract/byval interactions, broader layouts and target execution remain open. |
| `catch_combined_error_set_tags`; existing `catch_multi_family_payload.elisa` | Composite error sets lose family identity or use family-local ordinals/layout when dispatching a combined result. | Extract only top-level error-set families (commas inside `Family{Tag, ...}` separate tags), then match Stage0 canonicalization exactly: order families by canonical family name, preserve declaration order within each family, apply each family's selection independently before assigning codes, and size payload storage from the selected variants only. Verify raise/propagation, direct and extern ABIs, and statement/expression payload catches at `-O0`/`-O2`; include cross-compiler callers so self-consistent but ABI-incompatible tags cannot pass. |
| `aggregate_all_region_origins` | Only first aggregate field's lifetime retained. | Reject escape regardless of field order. |
| `branch_all_region_origins` | Only one if/match/catch result contributes lifetime. | Reject any path returning expired backing. |
| `call_summary_unknown_escape` | Unknown/generic/indirect call assumed nonretaining. | Conservative rejection or retained allocation. |
| `borrow_after_conditional_move` | Move hidden on one incoming CFG edge. | Reject post-join use without reinitialization. |
| `loop_carried_loan_and_move` | Backedge loses live loan or consumed owner. | Reject invalid next-iteration access. |
| `argument_evaluation_invalidation` | Later argument reallocates an earlier borrowed argument. | Reject or evaluate with a specified safe copy. |
| `view_live_across_rehash` | Address stable in small tests, invalid after capacity growth. | Reject mutation during loan. |
| `defer_keeps_region_live` | Scratch reset occurs before deferred read. | Correct cleanup trace; no stale read. |
| `partial_construct_oom` | Failure cleans uninitialized field or leaks prior field. | Exact cleanup of completed fields only. |
| `zeroed_invalid_reference` | Current Stage1 emits a write through a zeroed non-null reference (reproduced in the current gains review). | Reject invalid construction or enforce definite initialization before every use; cover nullable and initialized-reference positive twins and aggregate/call carriers. |
| `allocation_size_overflow` | Count/stride/header computation wraps. | Checked failure before allocation/access. |
| `narrowed_tag_invalidated` | Variant/nonnull fact survives mutation or reentry. | Recheck or reject invalid access. |
| `noalias_forwarded_backing` | Distinct headers point at common backing. | No invalid alias promise; equal results on/off. |
| `pool_stale_generation` | Recycled slot revives an old handle. | Reject old handle, including test counter exhaustion. |
| `thread_static_mutable` | Static lifetime mistaken for shareability. | Reject unsynchronized mutation. |
| `scoped_thread_error_exit` | Parent drops region before workers complete. | Join before cleanup on all recoverable exits. |
| `ffi_retain_temporary` | Foreign callback retains ephemeral Elisa storage. | Require owned lifetime/copy or unsafe contract. |
| `python_nested_failure` | Partial nested conversion mismanages Python refs. | Defined exception and balanced cleanup. |
| `wasm_growth_host_view` | Host reuses typed-array view after growth. | Refresh/copy with valid lifetime. |
| `proof_timeout_check_retained` | Timeout treated as success. | Runtime guard remains or compilation fails. |
| `required_body_decline` | Build succeeds with missing exported function. | No published artifact; named diagnostic. |
| `semantic_gate_bypass_output` | Ordinary build bypasses mandatory checks. | Reject bypass or classify explicit unsafe artifact. |
| `easm_unknown_opcode` | Unmodeled instruction treated as harmless. | Verification failure on safe path. |

### M.4 Harness correctness

- [ ] Classify pass, expected diagnostic, expected checked failure, crash, timeout, missing prerequisite, unsupported target, and harness failure separately.
- [ ] For runtime-negative tests require the intended safety-failure reason/site; an arbitrary SIGSEGV is not an acceptable substitute for a bounds trap. Use target-specific trap expectations or a stable runtime failure marker.
- [ ] Make negative tests fail if a compiler crash substitutes for a diagnostic, or if an executable unexpectedly succeeds.
- [ ] Record total expected/executed/skipped/cached cases. Required safety suites must not silently skip unavailable compilers/runtimes/solvers/targets.
- [ ] Pin compiler, runtime, toolchain, solver, target, flags, and seed in machine-readable result manifests.
- [ ] Use content-based cache keys covering all source/runtime/test/tool dependencies and relevant environment values. Audit current gate keys before counting cached evidence.
- [ ] Run release gates without caches; never treat a cached green run as a fresh measurement.
- [ ] Store/minimize fuzz failures and promote each confirmed bug into a permanent deterministic regression.
- [ ] Set explicit compile/run time budgets and isolate each test's outputs/processes. Never kill unrelated compiler processes to recover a timeout.

### M.5 Commands and execution policy

Existing repository commands to use when implementing and validating changes (not executed for this document update):

```sh
# First inspect the scripts' prerequisites and select the intended compiler/runtime.
# Do not reseed or replace shared binaries blindly while another task uses them.
bash scripts/assert_stage1_fresh.sh
bash scripts/check_runtime_drift.sh

# Relevant starting checks; each script's compiler-selection behavior must be audited.
bash test/parity/backend_and_llvm/values_and_layout/bounds_default_smoke.sh
bash test/parity/backend_and_llvm/values_and_layout/array_bounds_smoke.sh
bash test/parity/ownership_and_borrowing/affine_and_linear/reference_reborrow_smoke.sh
bash test/parity/ownership_and_borrowing/affine_and_linear/lmut_alias_smoke.sh
bash test/parity/regions_and_memory/region_inference/region_owner_leak_smoke.sh
bash test/parity/regions_and_memory/region_inference/region_threaded_ownership_smoke.sh
bash test/parity/regions_and_memory/automatic_memory/loop_region_reuse_smoke.sh
bash test/parity/effects_and_concurrency/concurrency/thread_real_smoke.sh

# Full acceptance and independent bootstrap/runtime checks.
ELISA_GATE_PROFILE=full ELISA_GATE_NO_CACHE=1 bash test/parity/run_all.sh
bash test/parity/self_host_gen3_smoke.sh
bash test/parity/runtime_library/runtime_object_and_profiler/self_host_runtime_smoke.sh
```

**Measured implementation record (2026-09-24):** On commit `5310488b`, the uncached full profile enumerated 455 checks and was run with the pinned Stage0 binary (`66ab0687c9c488ccfe571eedbe71a5e05a2e7442b266d317787b7824786f95e5`) and a freshly built Stage1 snapshot (`ca36c01692b2b04b60ee6e52c8fa756575ffddbae772e2928adad53f1195b38c`). The run completed `resolve_smoke`, `self-hostable`, `malformed_input_smoke`, `adversarial_differential_smoke`, and a number of runtime/allocator checks before stopping with two actionable failures; the rest of the 455-check profile is **unverified**, not passed. `driver_acceptance_smoke.sh` passed the bare lane's existing six-reject-gap ratchet, but the with-stdlib lane reported nine reject-gaps against a zero ratchet (`affine_borrow_ok.pos`, `catch_subset_exhaustive`, `darray_struct_element`, `dict_index_scalar_projection`, `field_arg_to_mutable_ref`, `ref_readonly_path`, `struct_pattern_type_mismatch`, `tuple_pattern_arity`, and `tuple_scalar_element_mismatch`). Replaying those nine with the pre-RegionId Stage1 snapshot (`001a5b249677aafe85f110934ed44c8cf28ba5a7ca8b3cc5085f66552991925c`) reproduced all nine Stage0-accepts/Stage1-rejects outcomes, so this slice added no new driver-parity gap; the positive affine-borrow rejection remains an existing Stage1 over-rejection. `compile_time_smoke.sh` also failed its historical baseline: it reported 223.0 versus 61.0 (3.66×), with 289.8 s Stage1 CPU and 1.30 s reference CPU. Follow-up standalone measurements were noisy and not a controlled paired comparison: pre-RegionId Stage1 measured 115.7 s, while the optimized fresh product (`f7938d2a0ca71bc1531dba3c0a63910c19be5dabb2fa8af7381a7cbf63954822`) measured 106.0 s, but both ratios are dominated by a very small and varying reference time. Do not rebaseline or claim the performance gate passes from these observations.

After the isolated hot-path follow-up, `scripts/stage1_build_support/self_host_gen2.sh` rebuilt Stage1 and `scripts/assert_stage1_fresh.sh build/self_host_region_ids_optimized1/elisac-stage1-gen2` passed. The fresh product passed `destroyed_view_lifetime_smoke.sh` at `-O0`/`-O2`, `region_scope_smoke.sh` on all 21 cases against pinned Stage0, `cross_module_fallible_return_smoke.sh`, and `test/repro/collections/fixed_arrays_json_and_queries/json_safe_api.elisa` compile-and-run at both optimization levels. `git diff --check` passed. These focused results validate the recorded slice only; the full uncached gate, differential corpus, broader adversarial differential run, self-host fixpoint, sanitizers, and non-native target matrix have not all passed on commit `77a20a6b`.

**Measured lexical-region safety milestone (2026-09-24; implementation based on inspection baseline `73e11a63`):** A minimized report found that Stage1 accepted an `@alloc` qualifier after an `Arena& alloc` declaration's block/function had ended; the same line-order-only defect allowed an `@inner` qualifier after a nested `region inner:` block had closed. The Arena-local path was also rejected by pinned Stage0 in the later-function and sibling-block repros, while Stage0 accepted the nested-region sibling repro, so the Stage1 safety rule follows lexical semantics rather than copying that Stage0 hole. Parser-created `__region_arena_local` annotations now receive an inclusive end line at their containing block boundary, just as bounded region-block annotations do. The boundary calculation skips all consecutive `Dedent` tokens, uses the next real token to exclude a sibling's line, and treats EOF as having no following source line; a nonpositive/unclosed extent fails closed in semantic scope resolution. `test/repro/regions_and_arenas/region_owner_identity/region_arena_owner_scope_leak.elisa` requires Stage1 to reject the two `@alloc` leaks and the `@inner` sibling use; `test/repro/regions_and_arenas/region_owner_identity/region_arena_owner_scope_live.elisa` is a same-block Arena-local positive control accepted by both compilers. A fresh `build/region_arena_scope_stage4/elisac-stage1-gen2` passed `assert_stage1_fresh.sh`, `region_scope_smoke.sh` (including 21 existing carrier-less cases and the new lexical regressions), `destroyed_view_lifetime_smoke.sh` (including live/last-use/shadow controls at `-O0`/`-O2`), and `cross_module_fallible_return_smoke.sh`; `bash -n test/parity/regions_and_memory/region_inference/region_scope_smoke.sh` and `git diff --check` passed. The measured binary identities and full invocation are in the S06 ledger below. This is lexical name visibility only: source-line intervals are not durable binder identity, same-line/macro/source-map behavior and all annotation producers still need audit, and canonical `RegionId`, CFG-based lifetime/provenance, reset/reallocation epochs, aggregate/path completeness, general call summaries, other targets, and the full gate remain open.

Validation identity for that milestone: Stage1 `build/region_arena_scope_stage4/elisac-stage1-gen2`, SHA-256 `0ebea0743d0873d1d16ae6af2c65698dd8ef437e60daedb662ce71f502069969`; pinned Stage0 `../../Go projects/Elisa-core/compiler/build/pinned_stage0/elisac`, SHA-256 `66ab0687c9c488ccfe571eedbe71a5e05a2e7442b266d317787b7824786f95e5`; runtime object `build/runtime/elisacore_runtime.o`, SHA-256 `386ff4310e2313a70cef597a7f1caa1a8db2a01c35e979eb2295936e47b7a192`. The Stage1 freshness assertion passed on this product. The three focused commands were run with `ELISA_STAGE1_BIN` set to that product, `ELISA_RUNTIME_OBJ` set to that runtime object, `ELISACORE_BIN` set to pinned Stage0, `ELISA_ALLOW_STALE_STAGE0=1`, and a distinct `ELISA_PARSE_REPORT` path for each script:

```sh
bash test/parity/regions_and_memory/region_inference/region_scope_smoke.sh
bash test/parity/regions_and_memory/view_lifetimes/destroyed_view_lifetime_smoke.sh
bash test/parity/error_handling/error_sets_and_unions/cross_module_fallible_return_smoke.sh
```

`bash -n test/parity/regions_and_memory/region_inference/region_scope_smoke.sh` and `git diff --check` also returned success. These results are targeted regression evidence; they do not replace the uncached full profile or establish other-target coverage.

**Confirmed S06 invalidation gap and follow-up (2026-09-24):** `check_destroyed_region.region_binding_id_at` applied `end_line` to `__region_local` but not to `__region_arena_local`. In `test/repro/regions_and_arenas/arena_reset_leaks/arena_owner_shadow_reset_leak.elisa`, an inner block shadows an outer `Arena& alloc`, resets the inner owner, exits the block, resets the restored outer owner, allocates a replacement element in that outer arena, and reads an older `outer_values` view. The fresh pre-fix compiler from commit `54a0dcd7` accepted this source and the executable returned `7`, the replacement element, instead of the original `65`: a concrete stale-alias read after storage reuse. Binding lookup now considers an Arena owner active only when its recorded lexical extent is positive and contains the use line; after the inner extent ends, the reset invalidates the outer binder's ID. A fresh Gen2 product (`build/arena_owner_scope_stage5/elisac-stage1-gen2`, SHA-256 `e545fc3a67c754ba945c952c859ce1f3b64b6d3618020f5781c0f33505876445`) passes `assert_stage1_fresh.sh` and rejects the repro before LLVM emission with `value "outer_values" cannot be used: region dependency facts were invalidated by destroy of region "alloc"`. `destroyed_view_lifetime_smoke.sh` requires that exact diagnostic and no `.ll` output at both `-O0` and `-O2`; its paired `test/parity/fixtures/view_lifetimes/arena_owner_shadow_reset_live.elisa` resets only the inner owner, compiles/runs at both levels, and returns the still-live outer value `65`. Existing stale-view negatives and live, last-use, and shadowed-region execution controls also pass. `region_scope_smoke.sh` passes its existing 21 carrier-less cases and lexical-scope regressions, and `cross_module_fallible_return_smoke.sh` passes. The pinned Stage0 hash remains `66ab0687c9c488ccfe571eedbe71a5e05a2e7442b266d317787b7824786f95e5`; runtime object hash is `386ff4310e2313a70cef597a7f1caa1a8db2a01c35e979eb2295936e47b7a192`. `bash -n test/parity/regions_and_memory/view_lifetimes/destroyed_view_lifetime_smoke.sh` and `git diff --check` pass. This removes one demonstrated shadowed-owner invalidation gap; the pass still derives identity from source-line intervals, other facts remain name-indexed, and complete CFG joins, alias copies, indirect invalidation calls, region epochs, all targets, and the full gate remain open.

**S06 follow-up: Arena-owner alias invalidation (2026-09-24):** A second minimized exploit, `test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_reset_leak.elisa`, initializes `alias: mutable Arena& = alloc`, calls `arena_reset(alias)`, allocates `[7]` through `alloc`, then reads a view created before reset. The pre-fix Stage1 product from commit `b8278e2e` accepted it and returned `7`, proving that destroying only the alias's binder ID missed the backing arena tracked by `alloc`. The invalidation pass now records simple owner-alias initializers against a canonical region-binder row, resolves through an existing local alias or region-tied parameter, and marks that root plus every tracked alias when `destroy`, `arena_free`, `arena_reset`, or `arena_rewind` invalidates storage. An initializer whose owner relationship cannot be resolved becomes an unknown root; invalidation through it conservatively marks every tracked region instead of guessing. `test/parity/fixtures/view_lifetimes/arena_alias_reset_live.elisa` is the precision control: resetting an independent inner arena through its alias must preserve the unrelated outer view and return `65`. A fresh Gen2 product, `build/arena_alias_identity_stage6b/elisac-stage1-gen2` (SHA-256 `69139ec5d904a607088c2efe8aa230dab9f34ab7e1691857cd7489be03bef4c9`), passes `assert_stage1_fresh.sh`; the expanded `destroyed_view_lifetime_smoke.sh` rejects the stale-alias repro before LLVM emission and runs both alias controls at `-O0`/`-O2`. The 21-case plus lexical-regression `region_scope_smoke.sh`, `cross_module_fallible_return_smoke.sh`, shell syntax check, and `git diff --check` also pass with pinned Stage0 hash `66ab0687c9c488ccfe571eedbe71a5e05a2e7442b266d317787b7824786f95e5` and runtime object hash `386ff4310e2313a70cef597a7f1caa1a8db2a01c35e979eb2295936e47b7a192`. This slice recognizes only initializer relationships expressible as a simple name, address-of, parenthesis/move, or pointer cast and only the Arena types represented by current parser owner annotations. Mutable owner rebinding, aliased fields/aggregates, indirect helper returns, alias types, path-sensitive invalidation, region epochs, and CFG joins remain open; unknown initialization is conservative only within the tracked invalidation analysis, not a substitute for canonical ownership facts. No full gate or cross-target result is claimed.

**S06 follow-up: local helper reset summaries (2026-09-24):** `test/repro/regions_and_arenas/arena_reset_leaks/arena_helper_reset_leak.elisa` demonstrated a stale read when `main` called a local helper that reset its `Arena&` parameter; the pre-fix Stage1 executable returned the replacement value `7` instead of the original `65`. The checker now derives per-parameter invalidation summaries for local functions, iterates to a fixed point so wrapper chains are covered, resolves simple local `Arena&` aliases inside those helpers, and applies the summary to the caller's active owner binder. The regression deliberately places the wrapper before the alias-reset helper and requires rejection before LLVM output at `-O0` and `-O2`; `test/parity/fixtures/view_lifetimes/arena_helper_reset_live.elisa` confirms that calling a known no-reset helper preserves the independent outer value and returns `65`. Summary discovery is restricted to functions with a syntactically recognized `Arena&` parameter, and call traversal covers direct calls plus the currently implemented transparent wrappers and common binary/index/field paths. Named-argument remapping, extern/indirect/unknown-call invalidation, alias types, calls hidden in unvisited aggregate/control-expression forms, mutable rebinding, and CFG/path sensitivity remain open; those gaps are represented by the untracked named-reset and opaque-reset repros awaiting the next slice. A fresh self-hosted Gen2 product `build/arena_helper_summary_stage7b/elisac-stage1-gen2` (SHA-256 `a380ba9766a598e58d704d65cd5a496ac3f4e148a66d2f9f3667f2bfa9713dd1`) passes `assert_stage1_fresh.sh`, `destroyed_view_lifetime_smoke.sh` at `-O0`/`-O2`, `region_scope_smoke.sh` (including the 21 carrier-less cases and lexical regressions), and `cross_module_fallible_return_smoke.sh`; `bash -n test/parity/regions_and_memory/view_lifetimes/destroyed_view_lifetime_smoke.sh` and `git diff --check` pass. Validation used pinned Stage0 SHA-256 `66ab0687c9c488ccfe571eedbe71a5e05a2e7442b266d317787b7824786f95e5` and runtime object SHA-256 `386ff4310e2313a70cef597a7f1caa1a8db2a01c35e979eb2295936e47b7a192`. This is a measured direct-local-call slice, not a general effect or lifetime summary proof; no full gate or cross-target result is claimed.

Some current smokes hardcode compiler/runtime paths or assume macOS trap/link behavior. Fix their selection/portability before using them as cross-target evidence; setting an environment variable is not enough if the script ignores it. Use isolated output directories and explicit compiler hashes. For a documentation-only update, validate document structure and preservation rather than running expensive compiler gates with no implementation changes.

## N. Formal assurance and limits of testing

**S28 — a tractable soundness argument.** Develop alongside S02–S06, not as a last-minute stamp.

- [ ] Define a small operational semantics for places, values, allocations, region epochs, ownership, loans, tags, and cleanup.
- [ ] State well-formed-store invariants: every safe reference points to live appropriately aligned initialized storage of a valid type; loans permit the current access; owners release only their own live allocations.
- [ ] State and prove/check core progress and preservation lemmas: a well-typed safe step preserves invariants or reaches a specified checked failure, including scope exit/reset/drop.
- [ ] Prove joins and transfer functions conservatively approximate the reference semantics; identify which properties depend on external solver/analysis assumptions.
- [ ] Extend the argument to generics/substitution, function summaries/separate compilation, error cleanup, and thread transfer/happens-before.
- [ ] Specify a simulation obligation between typed safety IR and backend operations. Use translation validation or bounded equivalence checks for high-risk lowering/optimization patterns where practical.
- [ ] Keep an explicit TCB ledger: unsafe primitives, foreign implementations, LLVM/toolchain, solver encodings, assembly verifier models, and runtime/platform primitives, with owner and evidence for each.
- [ ] Use an appropriate proof assistant/model checker for the small core if chosen; do not mark the entire implementation verified because a simplified model has a proof.
- [ ] Document remaining assumptions and gaps honestly. Fuzzing and sanitizers complement the argument; they neither establish universal absence of bugs nor replace a correct model.

**Acceptance:** the written guarantee can be traced to semantic rules, analyses, lowering obligations, and specific trusted assumptions. A reviewer can identify exactly where the implementation relies on testing versus mechanically checked proof.
