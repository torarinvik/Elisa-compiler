# Design and implementation stages

## Goal

Make a body-only edit pay for the changed function's semantic analysis and code generation, while reusing results for unaffected functions. The first target is the paired `check_ungranted_panic` and `check_mutable_global_authority` work: the current path scans bodies in both passes, and the authority pass rebuilds its function/global indexes and effect closure on each invocation. The reported 993-second paired diagnostic interval is the motivating workload; its exact phase timing must be captured on the same seed and box before and after each milestone.

Cache reuse is valid only when it produces the same diagnostics, inferred effect rows, and compiled behavior as a cold full compile. A cache miss, unsupported syntax, changed compiler semantics, or invalid cache data must take the ordinary full path.

## Current seams and limits

`src/driver/elisac_includes.elisa` expands includes into one flat source buffer and carries an original-file line map. Generated-source diagnostics compose that map to preserve original file and line locations; when no include map exists, the driver composes an identity map. Columns still refer to the generated buffer. `src/driver/elisac.elisa` tokenizes and parses that buffer into one `Ast::File`, then calls `run_semantic_gate` before creating one LLVM module. This means the first implementation should cache function bodies inside the translation unit; treating include files as independent compilation units would change name lookup and module semantics.

In `src/semantic/semantic_api.elisa`, `collect_effect_sources` runs before `check_ungranted_panic`, and `check_mutable_global_authority` follows it. The body passes still compute from current AST facts: zero-fact records bypass supported body walks, direct-call-only records can seed Global-authority inference after current target resolution, and Global-permission axes project current direct facts for flat bodies without local bindings. Both call-based projections fall back to the AST when ordinary global lookup resolves the callee spelling, preserving the cold walk's callee-identifier read. `check_mutable_global_authority` still creates a fresh `GlobalAuthority`, collects declarations and lexical indexes, closes call/effect rows, publishes rows to `SymbolTable`, and walks unsupported or fact-bearing bodies outside the direct-call-only case. Its numeric function slots, lexical scope numbers, AST nodes, offsets, and interned references are invocation-local and cannot be written to disk as identities.

The compiler has content-addressed caches for a complete unchanged stage1 object build in `scripts/elisac_stage1.sh`, plus build/runtime object provenance helpers. Those caches do not help when one function changes because the object key covers the complete compile invocation. The semantic sidecar is an opt-in prototype; it currently saves narrowly eligible body walks in the Global-authority, effect-source, panic-coverage, and Global-permission passes. It does not cache codegen, pass-level indexes, closure construction, or diagnostics.

The backend has a useful body boundary: `src/backend/module_emission/codegen_module.elisa` declares module entities before `emit_module_bodies`, and `src/backend/declarations/codegen_declare.elisa` contains `emit_function_body`. It currently emits into one shared LLVM module. `src/backend/llvm_c.elisa` binds bitcode writing, but not bitcode parsing or module linking. Reusing a body therefore needs an explicit fragment restore path; skipping `emit_function_body` alone would leave the new module without that body.

## First semantic artifact

The persistent unit is a **function body fact record**, not an AST, `SymbolTable`, or LLVM object. One record is produced for each supported function after the current declaration and import environment is known. A single per-invocation collector should supply facts to both panic/effect analysis and mutable-global authority analysis. The existing full implementation remains the reference path while the collector is introduced.

Schema version 1 should contain:

```text
CacheHeader {
  format: "elisa-semantic-facts"
  schema: 1
  compiler_semantic_fingerprint: Digest
  language_and_semantic_options: CanonicalOptions
  translation_unit: CanonicalPath
  include_graph_structure_fingerprint: Digest
}

FunctionRecord {
  key: StableFunctionKey
  declaration_api_fingerprint: Digest
  body_fingerprint: Digest
  dependencies: [Dependency]
  observations: FunctionBodyObservations
}

StableFunctionKey {
  source_path: CanonicalPath
  lexical_module_path: [Name]
  owner_kind_and_name: Optional[CanonicalOwner]
  function_name: Name
  canonical_generic_shape: CanonicalTypeText
  canonical_parameter_types: [CanonicalTypeText]
  canonical_return_type: CanonicalTypeText
}
```

The function key excludes signature effect rows: changing an effect contract should keep the function's identity so dependents can be invalidated through its changed API fingerprint. It includes the owner and lexical module because equal method names in different protocol/impl/module scopes are different functions. Overload identity uses canonical source-level types, never `DeclId`, `TypeId`, parser offsets, AST handles, or table slots. If the language permits return-type-only overloads, the return type in the key keeps those distinct.

`declaration_api_fingerprint` covers all caller-visible properties: parameter and return types, generic constraints, defaults and labels, receiver mutability/state, declared effect row, and ABI-relevant attributes. The exact canonical type/effect encoding must be versioned. Fingerprint equality is meaningful only within the compiler semantic fingerprint.

`body_fingerprint` is initially a digest of the function body's token sequence, excluding the declaration signature and surrounding trivia. The token sequence retains literal/name/operator spelling but ignores comments and whitespace. Diagnostic anchors are token-relative and remapped through the current source line map, so a body can move when text before it changes. If the parser cannot provide complete token bounds for a body, that record is non-cacheable.

`FunctionBodyObservations` must own only serializable values:

- Direct reads and writes of resolved mutable globals, including canonical global identity and access-site anchor.
- Local `can` grant and `trusted` firewall regions, with canonical effect references and lexical scope identity.
- Direct calls, including the resolved stable callee key, selected overload-set fingerprint, source anchor, and grant/firewall state at the call.
- Panic, signal, raw effect-call, and other effect-source sites plus the grant/firewall state needed to replay diagnostics.
- Callback handoff/returned-callee edges and generic instantiation identity when the collector can resolve them completely.
- Dependency records needed to prove that those observations still mean the same thing.

An anchor is a byte range relative to the exact body bytes, not an absolute file offset or line. Diagnostics are regenerated from current anchors and the current line map; serialized diagnostics are not authoritative. This lets an unchanged body move because another declaration was inserted before it.

The facts are direct observations. Do not persist a transitive effect row as if it were direct. Recompute the small call-graph closure from direct rows and edges every invocation at first. This makes caller summaries respond correctly when a callee body changes without rescanning each caller body. Later profiling can justify persisting closure results with reverse-edge invalidation.

## Invalidation contract

Each cache record is reusable only when its compiler fingerprint, options, stable key, body fingerprint, and every dependency fingerprint match. Initially a changed translation-unit include graph structure or compiler semantic fingerprint invalidates all records. The graph fingerprint covers canonical paths, include edges, and expansion order, rather than all file contents; hashing all contents here would turn every body edit into a complete cache miss. File content changes are accounted for by body, declaration, and lookup dependency fingerprints. Ordinary body edits should invalidate only that body record plus downstream closure and diagnostics that depend on changed facts.

Record the following dependencies explicitly:

| Dependency | What must be fingerprinted | Invalidation consequence |
|---|---|---|
| Resolved function call | Stable callee key and caller-visible API fingerprint, including effect row | Recompute call coverage and effect closure for the caller and reverse callers when the callee's inferred/exported row changes. A stable call edge does not require rescanning the caller body. |
| Overload selection | The full candidate set visible at the lookup point, with candidate API fingerprints and selection-relevant type data | Any candidate add/remove/change invalidates the call observation. |
| Positive name lookup | Resolved declaration identity and relevant API/type fingerprint | Re-resolve if the declaration or referenced API changes. |
| Negative or ambiguous name lookup | Fingerprint of every searched lexical scope, import set, wildcard/member-import set, and candidate-name set | Adding a previously absent declaration or import invalidates the body even though no old positive edge points to it. |
| Mutable global access | Canonical global identity, mutability, type, and layout/field/index information used by the operation | Reanalyze the access and its grant diagnostic if the global contract changes. |
| Type/layout use | Canonical type declaration plus fields, enum variants/payloads, packed/SoA layout, aliases, and generic arguments that affect resolution or ABI | Reanalyze bodies depending on that type; ABI changes also invalidate their codegen fragments. |
| Protocol/conformance lookup | Protocol method contract, implementation owner, candidate methods, and conformance/constraint result | Re-resolve affected calls and implementations if a method, protocol contract, or conformance changes. |
| Effect capability lookup | Alias members, permission `includes`, lexical origin scope, local `can` grants, and `trusted` filters | Recompute affected rows and diagnostics. `trusted` removes only the exact Unsafe members it names; Global and other families still propagate. |
| Import/module ownership | Canonical include path, lexical module path, import aliases, from-member bindings, and wildcard visibility | Invalidate positive and negative lookups in the affected scopes. |
| Compiler/build mode | Strict unsafe/global enforcement, runtime-std mode, feature flags, target-independent semantic options, and cache schema/compiler semantic fingerprint | Invalidate facts whose observations or diagnostics can differ under the changed mode. |

Name lookup dependencies must include misses. A cache that records only resolved callees is unsound: adding a same-scope function or overload can change which function a body calls. Scope identities are canonical lexical module paths rooted in the canonical source path; in-memory scope integers are never persisted.

When a function's body facts change, invalidate its direct row and outgoing edges. Rebuild effect closure. If the resulting exported/inferred row changes, walk the reverse call-edge graph and rerun call-site grant diagnostics for affected callers. A changed body that preserves its externally visible row need not invalidate caller bodies. This is the first point where compounding reuse becomes useful: unchanged callers keep their resolved body facts while their small edge checks consume the new callee row.

The following values must never cross the disk boundary: `Ast::Expr`/`Ast::Decl`/`Ast::Pos` handles, `DeclId`, `TypeId`, `RegionId`, numeric module/function slots, local binding ordinals, intern-table indices, arena addresses, and `GlobalAuthority` scope or row indices.

## Fail-closed behavior

Version 1 should mark a record non-cacheable if the collector cannot record a complete dependency or observation for any construct in its body. The compilation may still proceed through the existing checker; it simply rescans that function on later invocations. Cache read errors, digest/schema mismatch, unsupported records, and incomplete writes are misses. Write a complete snapshot to a temporary file, validate it, then atomically rename it. Never merge a partial cache with current semantic output.

The first collector should reject caching, rather than guess, for unresolved or ambiguous calls, dynamic/indirect calls, lambdas and callback flows whose source cannot be represented, unsupported generic instantiations, macro/static-generated bodies without a stable generated-source fingerprint, unknown AST variants, and cross-boundary declarations whose ownership cannot be tied to a canonical source/module key. These limitations should be explicit counters so tests and real builds show what fraction of bodies reuse.

Effect and grant facts must keep declared and inferred rows distinct. Preserve mandatory-vs-inferred row semantics and canonical effect references. The existing `test/parity/ownership_and_borrowing/global_authority/mutable_global_authority_report.elisa` and `test/parity/ownership_and_borrowing/global_authority/global_permissions_smoke.sh` provide a useful row oracle; the existing row reporter is not itself a persistent cache fingerprint.

## Code generation stage

Semantic facts are the first milestone. Once the semantic cache is byte-for-byte equivalent to a cold run, reuse function bodies in a fresh module. Keep module-wide declaration, global, type-layout, and ABI construction current, then load cached bodies only when the function API, referenced global/type layouts, callee ABIs, generic arguments, compiler backend fingerprint, target triple/data layout, and codegen options match.

The natural generation hook is `emit_function_body` after all declarations have been entered into the current module. The required restore hook needs LLVM bitcode reader and module-link APIs in `src/backend/llvm_c.elisa` (or an equivalent narrow bridge), plus a stable way to create a function-body fragment that shares the current module's identified types and declarations. The current binding only writes bitcode. Do not treat saved object files as a substitute for this step: they skip neither semantic analysis nor changed-module IR construction.

Start codegen reuse with `-O0`, without debug/profiling/coverage metadata, and with deterministic per-function fragments. Verify linked IR before emission and compare executable behavior/object semantics against a cold compile. Keep module-wide optimization as a full step: the current LLVM `-O2` pipeline can inline and optimize across functions, so reusing already optimized function fragments would change optimization opportunities. A later ThinLTO-like design can import dependency bodies and cache per-module summaries, with its own parity gate.

## Implementation stages and acceptance

1. **Instrument the baseline.** On the exact local compiler seed and host in a quiet window, record phase wall/CPU time for `check_ungranted_panic`, `check_mutable_global_authority`, their combined interval, number of function bodies visited, number of resolved calls/edges, and current diagnostics/effect-row report. Do not infer the 993-second cost from unrelated historical self-host timings.
2. **Collect and bind facts.** The opt-in driver path now passes the exact analyzed source and tokens alongside the AST, while policy options still come from the original source. Ordinary, expanded `static generate`, and early `pymodule` gates use the paired frontend inputs. The collector remains deliberately narrow; unsupported bodies stay cold. The separate shadow observer remains observational and must not be confused with checker reuse.
3. **Persist and consume one proven case.** An opt-in sidecar uses bounded no-follow, nonblocking reads, schema/semantic/options validation, recollection against current source, exclusive temporary-file creation, and atomic rename publication. A symlink or FIFO at the cache-file path is a miss; a stale or pre-existing temporary path fails publication closed instead of being followed. These flags protect the final path component only; the configured cache directory is not pinned against symlink substitution. Every candidate body is rescanned before its current facts can authorize a skip; prior record flags and counts are only hints for body matching. The checker uses current-source-verified, uniquely anchored, cacheable zero-direct-fact top-level bodies to skip Global-authority inference/report walks, repeated effect-source scans, and two panic-coverage body scans. It also replays direct-call-only records into Global-authority inference after resolving targets against the fresh function index, and projects current direct facts into Global-permission Read/Write axes for flat bodies without local bindings. Both retain function slots and closure/row work. The direct control compares diagnostics and canonical rows with Global-permission enforcement enabled, and asserts effect-source, panic-coverage, and Global-permission axis counters. The CLI control covers cold/warm/body/option invalidation, a valid-checksum forged sidecar, corrupt-cache fallback, and asserts GA plus effect-source, panic-coverage, and Global-permission axis counters. These expanded controls have not been run against a fresh Stage1 product. Both available products checked—the default `bin/elisac-stage1` and `build/goal-compiler-latest-b11e/bin/elisac-stage1`—report provenance schema `elisa-stage1-provenance-v1`, while the current checker requires v5. A fresh seed attempt using a Stage0 binary rebuilt from the current dirty Go tree (SHA-256 `83d2e903…91bb2`) with a 12 GiB guard exited 1 during semantic analysis; its log contains 97 located non-warning diagnostics and 32,078 warning rows (`/tmp/elisa-incremental-current-seed.log`). It did not produce a current Stage1 binary. This narrow checker-work reduction is not an end-to-end performance result.

Gate W later seeded the frozen compiler source at HEAD `423420b143cb59babaff6659b5d178470c34eaf9`
with clean Core HEAD `cbaa661924bc481c8769c9cdd1d6906e9819d87e` and Stage0 binary SHA-256
`de9801afab1c61a487fdd44aa13ef9565d3581b0ac6ccb212bb97166a63fb068`. Its snapshot manifest
records 6,413 tracked paths and a source-tree match at freeze. Stage0 exited 1 before creating
`elisac_stage1.o`; the log has 25,398 warnings and 113 non-warning diagnostics
(`/private/tmp/elisa-stage1-source-snapshot-20261018-gate-W.log`). The machine-parser borrow
diagnostics present in Gate V are absent in W, but V used a different Stage0 revision, so the
count change is not a controlled source-only comparison. Gate W produces no Stage1 runtime or
incremental-reuse qualification.

Gate X used the same Core HEAD and Stage0 binary as W, with a different frozen compiler source
snapshot (tracked working-diff SHA-256 `fe2b695993f0a4233b25c3b7b68e8d5b5119a33d2cbf35267876fea1c2bd3009`).
It also exited 1 without producing Stage1 and reported 25,398 warnings and 114 non-warning
diagnostics. The broadened request-region signatures did not clear the resolver lifetime
cluster; the 11 `resolve_expr_walk` argument-6 errors and the related `resolve_flow`, `resolve`,
and `semantic_api` errors remain. Gate X added a region-binding mismatch at
`driver/elisac_source_probes.elisa:285`, where the `request` region is bound to both `borrow`
and `request`. This is a useful same-bootstrap comparison with W, but X also changes the EASM
proof source and still provides no Stage1 or incremental runtime qualification. The live source
has since changed `run_semantic_gate_with_lookup_context` to bind its context to `@request`,
matching the Semantic API; Gate X predates this wrapper correction, which Gate Y later checks
against the matching signatures.

Gate Y froze compiler HEAD `a350f7f87559e2192ad20a9100398e1ccb92c1ac` with tracked working-diff
SHA-256 `7c2a5d21812a6d2934453bde0452063b644d05294fbc54e13685342d85b679ef`; the frozen `src/`
matched the live tree at freeze. It used clean Core HEAD `cbaa661924bc481c8769c9cdd1d6906e9819d87e`
and Stage0 SHA-256 `de9801afab1c61a487fdd44aa13ef9565d3581b0ac6ccb212bb97166a63fb068`. Stage0
exited 1 and produced no Stage1 object. The original log was overwritten by a duplicate seed
refusal and contained 84 NUL bytes, so the owners repeated the same frozen inputs with a separate
StoreScan trace log. That clean rerun also exited 1 without an object and contained 25,398 warning
lines and 111 non-warning diagnostic headers. The source-probe `request`/`borrow` mismatch from X
is absent. The clean trace has 43 broad `call may store` reports; 14 use the function-local-
reference wording. Thirteen resolver reports are formal-6 cases: `from=3` is a local
`darray[sview]` lexical-binding array (11 in `resolve_expr_walk`, one in `resolve_flow`, one in
`resolve`), while `from=1` and `from=2` are not local. The separate `semantic_api` report is
formal 22 from a stack `SymbolTable`. Core emits these diagnostics through its Go
`queueCallArgumentStoreChecks` / `returnBorrowCallArgStoreFlow` path. The trace identifies the
source argument but stops at the direct `AddrOfExpr`; it does not yet prove the internal StoreFlow
summary edge. A six-formal reproducer is structural evidence, not yet a source-matched explanation
of that edge. The separate `STORESCAN`/`CHAIN` rows at `key.reserve` come from Core's
`region_struct_target_store_scan` analysis and must not be treated as proof for the
`LOCALSTORE` diagnostics. A W-to-Y multiset comparison keyed by relative source path and full
diagnostic message, ignoring line/column spans, found 109 common non-warning records, four W-only
and two Y-only. The four
removed are the `driver/project.elisa` start-trim postcondition, loop-decreases warning, and two
loop invariants; the two added are the `bytes_trim_end_from` postcondition and an
`backend/easm_operand_scan.elisa` `scan_instruction` postcondition. Exact path/span/message
multiset comparison instead yields 102 common, 11 W-only, and 9 Y-only records because some EASM
diagnostics moved; comparing unique exact keys yields 96 common, 9 W-only, and 6 Y-only.
The grouped comparison describes message-level changes, not one-to-one span correspondence. The
assoc-index wrapper also had one invariant and two postcondition failures.
Neither Y run qualifies semantic reuse or runtime parity because neither produced a Stage1
compiler. The clean trace rerun uses the same pre-fix Core Stage0 and is diagnostic evidence only.
The unresolved formal-6 StoreFlow reports later prompted Core commit `1366c770`, which suppressed
scalar DArray push flows using the resolved argument type. Review found that pointer-to-integer
casts can preserve address provenance, including through scalar locals and helper returns whose
StoreFlow summary currently drops scalar return edges. An expression-independence WIP narrowed
the direct case but did not cover those paths, so Core commit `e97b9983` withdrew the shortcut;
`region_store_flow_summary.go` now matches the prior Core baseline `cbaa6619`. The restored-source
focused StoreFlow/StoreScan controls passed in 0.545 seconds. These are Core-only results and do
not resolve Gate Y's diagnostics or qualify a Stage1 build or incremental speedup.
Core `b5df0720` now has an uncommitted reserve-specific StoreFlow summary path and a new focused
test. At this snapshot the handling is not yet propagated through the other retention consumers:
local view provenance, filled-value analysis, struct-target scanning, parameter-write scanning,
and StoreFlow edge-kind analysis still classify `reserve` through the broad
`containerGrowthMethods` set. That set also drives allocation/region inference, where reserve must
remain a growth operation, so retention analysis needs its own operation-specific payload
classification and direct scanner controls. This review does not attribute Gate Y's `LOCALSTORE`
reports to those separate analyses. The builtin implementation validates reserve's sole argument
as `usize`, returns the receiver, and invalidates receiver-derived views; this supports excluding
capacity from retained payload while preserving receiver mutation. A separate repro checkout is
testing StoreScan/local-provenance behavior for the `name`→`key` `RAISE`/`CHAIN` path. It is not the
current Core working tree. Its six focused reserve/alias tests pass as structural checks, but its
synthetic helper-return test injects handled return names rather than exercising the full callee
summary; cross-function scalar-formal address provenance remains open. Keep that scalar-push
optimization unpromoted. Neither candidate yet has a source-matched Stage1 qualification.
After the freeze, the live `semantic/assoc_index_bound_marker.elisa` removed three ghost
postconditions present in Gate Y and changed the scan body; its proof checker has since been
updated in the live worktree, but that updated proof has not been run against a current compiler.
The `driver/project.elisa` trim loops also changed after Gate Y, and
`check_project_whitespace.py` was updated to follow them; that proof control likewise has not
been run against a current compiler.
The live `semantic/linear_checked_arithmetic.elisa` source and its proof fixture also changed, as
did `driver/wasm_abi_type_classification.elisa`, `semantic/view_return_origins_sorted.elisa`, and
`backend/easm_model.elisa` with their proof controls. The separately named `storeflow-patched`
snapshot's
`GATE-V-MANIFEST.json` pins compiler HEAD `423420b1` and overlays only
`parser_stmt_when.elisa`, `incremental_function_facts.elisa`, and `resolve_expr_walk.elisa` from
the live-vs-Gate-U delta. Its supplemental `snapshot.manifest` is stale Gate Y metadata. A direct
comparison shows the snapshot still differs from live `src/` in these five files. The old seed
attempt used Core `1366c770` (Stage0 SHA-256 `35af8e93bc6942f0310c59af3739bb527a5d5c896bb6b2d2b9ffb9c276b9dc6d`)
but terminated with status 143 (signal 15), emitting no diagnostics and no object. It is not a
current-source gate. Gate Y and its trace rerun also do not cover these current inputs.
The installed Stage0 at `/Users/torarinvikbjarko/Documents/Coding Projects/Go projects/Elisa-core/compiler/bin/elisac`
is a clean build of Core `e97b9983`, SHA-256
`7b3333859c1ed4fc8acb1eb46390e9995aab1f3fcd80175f3c79452243d42faf`. Core has since advanced to
merge commit `b5df0720` and then commit `0c3a8062`, which adds the reserve-specific StoreFlow
summary handling and regression. The installed e97 Stage0 binary does not represent that source.
A candidate was built at `/private/tmp/elisac-core-storeflow-reserve-current` from b5df plus the
reserve working diff (SHA-256 `a00b9417b94397cad09330da872589e13ba83e3aef9df063076ea279ef021737`),
with `vcs.modified=true`; its binary SHA-256 is
`6abed96431e437f9401a2804f043fb45c196d61b5af9229df171e22f894aac4d`. The Core semantic suite
passed on that candidate (`ok elisacore/src/semantic 118.448s`). Core then committed the exact
reserve source/test as clean HEAD `0c3a8062`; both changed file hashes match the full-suite input
manifest. A Mach-O comparison reports that all file-backed sections match the clean committed
build except four metadata differences: the 59-byte Go build-ID prefix in `__text`, 63 bytes in
`__rodata`, 64 bytes in `__go_buildinfo`, and one byte in `__data` for the `runtime.modinfo` string
length. The reserve functions' disassembly matches. Keep the dirty-tree VCS provenance explicit;
the binaries are not byte-identical. A clean committed Stage0 is available at `compiler/bin/elisac`, SHA-256
`0cc10df1e515ededcf3b85914620a8f0ec7d7899d6220e4c7c44e87ddf2859aa` (`vcs.modified=false`), while
the failed 515ac seed described below used the earlier `6abed964…` candidate binary.

The source-matched-at-launch Stage1 seed ran from
`/private/tmp/elisa-stage1-live-515ac-20261018-1025`. At launch, its 1,087-file `src/` and the
`elisacore_std/` tree matched live exactly. The exact content fingerprints from
`scripts/stage1_provenance.py inputs` matched between snapshot and live at launch: source tree
`c4f0ecbbdc8120c0b48edc9d0f7d835e6bb0dfa13b03453f0ad149255ef792fe`, build recipes
`a8a727f09ebdab279c1cde7d2b62e1226ff1a57c4d17484d880adc9383c44bba`, and source-stat fingerprint
`eb3c1fde3cd60fd01f0d8781f7b4b64e0f9e3a7e1d5d0561cbe007307a0e0864`. The run used LLVM/Clang
23.1.3 with clang SHA-256
`efdad95de9f1ee4863117fd89a89bdb1a2389298a6d3c444e042aadf92d95448`. An independent tree
inventory found 1,087 source files and 45 standard-library files with empty `diff -qr` at launch.
This snapshot has package metadata but no `GATE-V-MANIFEST.json`. The run later failed with status
1 and produced no Stage1 object. Its log contains 25,510
located records: 25,398 explicit warning rows, 30 proof-lint notices (28 invariants and two
loop-decreases), and 82 hard diagnostics (31 lifetime-store rows, 50 ensure-postcondition failures,
and one ghost-purity error). The 31 lifetime rows comprise 29 `call may store` errors and two
direct longer-lived-store errors. The 50 ensure failures include 40 in dirty files: 18
`linear_mul_safe`, nine EASM compose-span, five view-origin swap, five project trim, two EASM label
index, and one Wasm classification; the other ten are in untouched files. This is source
correlation, not a clean-baseline comparison. It has no resolver lookup-context
formal-6 report and no prior `semantic_api` formal-22 report; remaining lifetime reports include
`resolve.elisa:147` argument 2 and `semantic_api.elisa:867` argument 2. This is consistent with the
reserve-capacity false edge being absent, but does not prove causality: there is no same-source
unpatched baseline or exact resolver StoreFlow `(1,3)` / wrapper `(2,5)` summary. A located-record
multiset comparison with Gate Y reports 91 common, 20 Gate-Y-only, and 21 current-only
records. Gate-Y-only includes 14 local-store reports, two assoc-index postconditions, and one EASM
scan postcondition; current-only includes 16 linear-arithmetic postconditions and five view-origin
diagnostics. Gate-Y-only assoc-index failures and the current run's assoc-index diagnostics are
unqualified against the latest two assoc-index source edits; the parser diagnostic is likewise
stale against the scalar-parser commit. Other independent proof blockers include `project.elisa:202/221`, repeated
`linear_mul_safe` postconditions, `wasm_abi_type_classification.elisa`'s `classify` postcondition,
and the view-origin reference-swap/ghost-helper checks. These are not StoreFlow evidence. This is
not a controlled A/B: the Stage1 sources and Core bootstrap differ. Later live-tree comparisons
became unstable while other agents edited the checkout, so use the frozen source fingerprint for
this run and do not treat a point-in-time `diff -qr` list as the current mismatch set. A parser
edit after launch contributes one non-warning diagnostic, so the run qualifies only the frozen
pre-parser-fix snapshot's failed seed, not the latest live source. With no object, it also provides
no current Stage1 IR, assembly, runtime, or incremental qualification. The live
`check_project_whitespace.py` checker was updated for the post-Gate-Y trim loops, but its proof
control has not been run against a current compiler.

A separate seed, `/private/tmp/elisa-stage1-live-f54f-20261018-1035`, used the clean installed
Stage0 SHA-256 `0cc10df1e515ededcf3b85914620a8f0ec7d7899d6220e4c7c44e87ddf2859aa` and a frozen
`src/` plus `elisacore_std/` content fingerprint of
`9b4a82364500024f27396485ec90739bd1391ea16246db67aed9147c9b31106d`. It finished with status 1,
log SHA-256 `781015b229ec083660ba423ac8ad7042c934c594240788f6c1b527204a2f92b7`, and no object.
The 25,509 located rows comprise 25,398 ordinary warnings, 29 proof-lint notices (27 invariant
fallbacks and two loop-decreases), and 82 hard diagnostics (29 call-may-store lifetime errors, two
direct longer-lived-store errors, 50 ensure-postcondition failures, and one ghost-purity error).
Compared with the 515ac log by normalized path and message, 109 diagnostics are common, three are
old-only, and two are new-only; the parser scalar-step proof is cleared, while the updated
assoc-index scope proof still fails. Relative to the copied f54f source, 26 of the 50 ensure
failures are in four changed files (18 linear arithmetic, five view-origin, two EASM model, one
WASM ABI classification); the other 24 ensure failures and all 31 lifetime-store errors are in
source files identical to live at that comparison. These are source correlations across distinct
Core/source snapshots, not causal evidence for the reserve change.
The single ghost-purity error at `view_return_origins_sorted.elisa:35` comes from body assertions in
the frozen snapshot that were later removed in favor of an ensures relation. Thus 27 hard rows map
to changed source (26 ensures plus that ghost error); the other 55 are in files identical to live
at that comparison.
This is a distinct run from the failed 515ac seed above. Concurrent edits made live-source
comparisons unstable; at one later comparison, checkout hash `ef0ec9606e12a9930b68263eb851c9056cc68c209b960971e6e01e4511936ae3` differed in five source files, including `incremental_function_facts.elisa` with the new clone/reanchor spans. Bind this failed result and its 10-second phase sample only to the frozen fingerprint and Stage0 binary, not to current-source behavior or timing of the new spans.

A later validation run at `/private/tmp/elisa-stage1-live-f54f-current-20261018-1045` used frozen
reported frozen-input identifier `1aaa6e778e2fdc78465c89456c9a4a974f5ce9eed75099af8ed851ea341ad7c8` and the same
clean Stage0 SHA. The snapshot contains clone/reanchor spans but predates sidecar spans. A later
live comparison found two tracked source differences, both limited to timing instrumentation:
`elisac_incremental_cache.elisa` adds sidecar spans and `incremental_function_facts.elisa` removes
redundant effect annotations from clone/reanchor timer calls. The seed failed with status 1, log SHA-256
`53213c914ce021f70bebf2f6d96ca901357f102602f2863b52dd02fecf9cc7b2`, and no object. Its 25,491
located rows comprise 25,402 ordinary warnings (including four redundant `can Global{Read,Write}`
warnings on timer calls), 29 proof-lint notices (27 invariants and two loop-decreases), and 60 hard
diagnostics (31 lifetime-store errors and 29 ensure-postcondition failures). Compared with the
1035 run, ensure failures fell from 50 to 29 and the ghost-purity failure cleared: 16 resolved in
linear arithmetic, four in view-origin ordering, and one in WASM ABI classification. All 31
lifetime-store errors remained in unchanged source files. The two
`check_never_leak_threading_walk:118` and `semantic_api:867` lifetime errors remain. `ELISA_STAGE1_TIMINGS`
was unset on wrapper and compiler, so this run cannot report clone/reanchor span values; it is a
separate proof/source validation, not a timing run. The 29 remaining ensures are nine EASM compose,
five project trim, two each in EASM model, linear arithmetic, assoc-index scope, iterator alias,
and ownership lookup, plus one each in declaration-name position, reference-initializer typestate,
assoc-index bounds, view-origin ordering, and ownership flow. The four redundant timer-effect
warnings were removed from the live clone/reanchor calls after this run; that cleanup was not
validated by this snapshot.

A separate Stage1 retry used candidate Stage0 binary SHA-256
`b92221eb76e98f1e47b7f0f14659ffb8c1ee8f4da5390046b22afc591a2484c9`, built from detached Core
HEAD `cbaa661924bc481c8769c9cdd1d6906e9819d87e` plus a tracked diff (SHA-256
`cf73f04da2a67434c49d3cae7b0b8b2e3859f52bdc18663ad5c055e72af4ec9d`) and four untracked repro
tests (aggregate dirty-tree fingerprint `95a845f82975d2452ae8b432d7d0fad75d06abc6c8bb87ec4f10f812c6e712ac`).
It is a combined dirty WIP, not a single-change build. The input was the same reported
frozen-input identifier `1aaa6e778e2fdc78465c89456c9a4a974f5ce9eed75099af8ed851ea341ad7c8`
used above, not the current live Stage1 tree. The candidate run failed with status 1 and produced
no object. Its log is `/private/tmp/elisa-stage1-candidate-seed-20261018.log`, SHA-256
`4b073ca57045369277f3c0bb6560a9d9b3bad1e0dccbf975951eae1e96e667e8`. The exact tally is 25,510
located headers: 25,404 warnings by severity (25,402 `warning:` rows plus two unprefixed timer
effect diagnostics classified as warnings), 27 invariant fallback notices, two loop-decrease
fallback notices, and 77 hard diagnostics (27 ensure failures and 50 StoreFlow/lifetime reports).
The two timer calls at `elisac_incremental_cache.elisa:262` and `:266` report missing
`can[Global]` facts but are warning-level in this run. Against the installed clean Stage0 run on the
same frozen Stage1 input, hard rows changed from 60 to 77: StoreFlow/lifetime reports rose from 31
to 50, ensure failures fell from 29 to 27, and the two timer warnings were new. The raw `call may store` count rose from 29 to 45; the new set also
includes local-reference reports in `resolve_expr_walk.elisa`, `resolve_flow.elisa`, `resolve.elisa`,
and `semantic_api.elisa`, plus region-value reports in `check_readonly_ref.elisa` and
`check_call_argument_exclusivity_refs.elisa`. Static follow-up suggests the 14 new local-reference
reports concern a request-local lookup context passed synchronously through resolver helpers, with
no observed storage into the symbol table or session snapshot; they may be a no-escape summary
false positive, but this needs code-path confirmation. The two region-value reports are separate
and still need triage. Source review found the exclusivity helper has no current call sites and
returns neither local accumulator; the readonly checker passes a local `SymbolTable` through a
synchronous recursive walk and returns no table. These also look like possible no-escape false
positives around mutable out-parameters, pending confirmation against the candidate StoreFlow
summary. Three additional candidate-only reports say values escape their inferred region
in `check_borrow_after_move.elisa:1272`, `:1277`, and `:1278`; the two direct longer-lived-region
store rows in `check_global_permissions.elisa` are present in both runs. Thus the net StoreFlow/lifetime
increase is 16 new call-store rows plus three new scope-escape rows, not a change to those two
existing direct stores. The diagnostic delta alone does not establish whether the new reports are
soundness gains or regressions. The two assoc-index-scope ensure failures absent from the candidate
output were still present in the frozen source, so this is changed proof behavior from the combined
Core WIP, not validation of a Stage1 source fix. The live Stage1 tree has since changed three files
(`assoc_index_bound_marker.elisa`, `assoc_index_impl_scope.elisa`, and
`linear_checked_arithmetic.elisa`); this run does not cover those edits. The live tree also gained
explicit timer grants after this candidate snapshot; the later clean-Stage0 seed below includes
them, though it failed on other proof diagnostics. The
candidate's enclosing driver function already carries global effects and neighboring timer calls
are accepted; a branch-local effect-fact issue is another possible explanation for the two missing
local grants, so the diagnostic does not establish the root cause. A later clean-Stage0 seed below
includes the explicit grants and reports no hard `can[Global]` failures at those sites, though it
still reports ordinary effect warnings for `Abort`, `Memory`, and `Unsafe`; the broader seed failed
and does not establish a complete fix. No timing environment was enabled, and the failed candidate
seed provides no Stage1 artifact, parity, or incremental-performance qualification.

A subsequent installed-clean-Stage0 run used the seed owner's launch-time combined `src` plus
`elisacore_std` fingerprint `18b864939acc553e997670dd9c3fd97e5877a7ad1f8f17a32043dbefad1f41c5`
(1,132 files). It used the same Stage0 SHA above and the timer-grant and three assoc/arithmetic
edits reported present at launch. The owner says the later `backend/easm_compose_text.elisa`
named-local rewrite postdates this seed. The scratch path was reused and changed after the run, so
the reported launch fingerprint is the source identity; rehashing its current contents or comparing
them with the current checkout does not establish the compiled bytes.
The run failed with status 1, produced no Stage1 object, and wrote
`/private/tmp/elisa-stage1-source-fixes-seed-20261018.log` (SHA-256
`17182d484f985ad9b63ea527251a800f48d195c000edc25ed8d9b933aa5aa1c2`). Its 25,492 located rows
are 25,402 warnings, 27 invariant fallback notices, two loop-decrease fallback notices, and 61 hard
diagnostics: 30 failed ensures and 31 lifetime/store reports (29 `call may store` rows and two
direct stores at `check_global_permissions.elisa:336` and `:349`). The two candidate missing-
`can[Global]` warnings are absent; warnings for other effects at the timer calls remain. The
`line_is_impl_scope_from` ensures absent in the combined-Core candidate output are also absent here.
A normalized comparison with the old 1045 log shows its two `linear_mul_safe` ensures at lines 62/63
are absent, but four ensures at lines 47, 50, 66, and 67 plus an `easm_operand_scan.elisa:537`
ensure appear. The earlier scratch source directory was reused and later changed, so this raw log
comparison is triage only, not a controlled source attribution. Use the seed owner's launch-time
combined fingerprint rather than rehashing the reused scratch path: a later inspection found the
directory had changed, and its present
contents do not prove the exact bytes compiled. The run also predates a later live edit to
`backend/easm_compose_text.elisa`; its nine `easm_compose_span` ensure failures do not validate that
new assertion form. This remains a failed proof seed, not Stage1 object, parity, or incremental-speed
qualification.

3a. **Replay one dependency fact.** Current-source-only direct-call records may replace a supported caller's Global-authority inference walk after ordinary global lookup misses and every target resolves uniquely against the fresh function index. Keep report walks and cold fallback. Add warm/cold controls for callee `Global.Read`/`Global.Write` changes, body relocation, and ambiguous target invalidation before widening eligibility.
3b. **Use a trusted process-local semantic session.** The driver’s
`run_semantic_gate_incremental_with_session` accepts an opaque
`Semantic::IncrementalSemanticSession` created by Semantic. Its private state stores
exact analyzed bytes, the complete serialized source/include graph identity, exact
options, input phase, semantic version, and a size-bounded typed snapshot validated
when it enters the session. Exact-input hits deep-copy the private facts and rebuild
source anchors from the fresh parse before skipping the fact collector. For body
edits within the same graph and options, the collector reads the private prior
snapshot directly, compares an exact declaration surface that retains function
headers, and reuses facts only for bodies with identical token streams; changed or
unsupported bodies are scanned. The binary snapshot codec remains the disk-sidecar
format. The report uses `prior=session` and `session=edit` when this path reuses a
body, while exact-input hits report `session=hit`.

The opt-in `elisac-stage1 semantic-session SOURCE` host retains one session across
`check` requests and reparses the source on each request. Each process is tied to
one source path and fixed environment options; callers start another host when
either changes. The opaque session and one reusable process-owned line-map buffer
outlive a request. The driver now opens `request_scratch` around source
processing, but parser/AST payloads and parser names remain typed in global
`@source`. The current Stage1 seed rejects request-region arguments at parser
calls, so this wrapper has not established per-request reclamation. The source
and name allocation lifetime remains unqualified until the parser representation
and API accept that boundary.
`test/parity/incremental_compilation/control_scripts/incremental_semantic_session_control.sh` exercises the protocol through
the Stage1 wrapper, including repeated requests and an edit that introduces then
removes a semantic error. A fresh Stage1 run is still needed to qualify session
reuse; this control has no RSS or allocator-growth bound, and request-region
reclamation is not yet implemented. The ordinary compiler entry continues to call
the session-disabled wrapper. Persisted sidecars still take
the current-source collector path because they are untrusted. Keep diagnostics on
the normal current-source path until a separate location-rebinding result format is
proven. The session stores only owned portable facts and grants, never AST,
SymbolTable, line-map, or LLVM handles. It keeps one bounded translation-unit
entry; changed admission inputs or invalid private snapshots clear it and run cold.

An exact session hit currently calls `ifc_clone_session_snapshot` before testing
whether source bytes match, then `incremental_reanchor_exact_snapshot` scans
declaration/token spans and mutates request anchors, reuse flags, and counters.
Simply moving the equality check ahead of the clone would expose session-owned
facts to those mutations. Source review narrows the split: reanchor reads retained
`bytes`, `direct_facts`, and `active_grants`, while it writes current anchors,
matched/reuse counters, `functions[*].matched_previous`, and
`self_assignment_ranges[*].reused_previous/complete`. A safe no-op optimization
can share immutable pools and move only these mutable fields into a request-local
overlay, or copy just mutable record/range metadata. Changed-source requests also
look eligible to read a retained snapshot directly: a static alias/lifetime audit
found no mutation counterexample, and the collector receives `prior` read-only
while building the replacement separately. Removing that clone still needs a
borrowed-view implementation that pins the session snapshot until collection
finishes; make the clone source parameter immutable as part of that change. The
live source now times clone and exact reanchor
separately, though the clone span includes non-exact prior-snapshot requests and
the spans have no matched profile yet. Add copy-byte/record counts and compare
complete cold/warm results; hold the session snapshot stable until semantic replay
ends and take the cold path on invalid self-assignment data. Every request still
lexes and parses the whole file, so the current host validates the trusted session
boundary but does not yet prove low-cost unchanged checks or edit-to-executable
speedups.

There is another no-op cost when the same driver request also enables a disk
cache through `ELISA_STAGE1_INCREMENTAL_CACHE_DIR`: `elisac_incremental_cache.elisa` admits the cache path before session
lookup, then its common tail re-encodes the snapshot and atomically writes the
sidecar even when `session_hit` is true. Live source now times serialization and
publication separately with `incremental-sidecar-encode` and
`incremental-sidecar-write`; both f54f snapshots predate these spans, so they have no
source-matched timings yet. A future skip must be conditional on a
known successful publication for the same path and content identity; set that
marker only after atomic publication succeeds. Cold starts, edits, and missing or
invalid sidecars still need publication. If a warm hit skips writing, preserve the
meaning of the existing `published=yes` report and add a separate skip/reuse
counter. Measure session-only and session-plus-sidecar modes separately, and
verify a fresh process can load the sidecar after repeated warm checks.

The ordinary `main` path consumes one request and returns. The semantic-session
and compile-session hosts open request regions around source processing;
compile-session also starts a fresh semantic-session region after 32 requests.
However, the parser API, AST payloads, and parser name store still declare
source-backed data in global `@source`, and the current exact-source Stage1 seed
reports request-region arguments rejected at parser call sites. These wrappers
alone therefore do not prove that a full parse generation is reclaimed. A
passing source-matched lifetime check and repeated-edit memory control are
required to establish which buffers die at request end and which remain
process-lived. Both hosts publish the new map into a reusable process-owned
lexer buffer. The semantic host calls
`PhaseTimer::request_start` and marks each completed check so semantic timing rows
exclude idle time between edits. Other process globals still need lifecycle review.

4. **Prove invalidation.** Compare warm incremental output byte-for-byte with cold output for: unchanged build; a body-only edit with unchanged API; a callee body edit that adds/removes `Global.Read` or `Global.Write`; a callee effect-contract change; adding an overload after a previous lookup; changing an import or alias that resolves a previous miss; changing a global from immutable to mutable or changing its type/layout; changing a protocol method contract/conformance; changing strict/global options; and corrupting or versioning out the cache.
5. **Add body codegen fragments.** Cache and restore eligible `-O0` LLVM function bodies in a newly created module, then test link validity, object/executable parity, and invalidation for function API, type/global layout, callee ABI, target, and codegen flags.
6. **Expand eligibility and optimization.** Add callback/generic/debug support only with explicit fingerprints and controls. Consider cross-function optimized reuse only with an import/summary model and runtime parity evidence.

The semantic MVP passes only when warm and cold diagnostics, canonical effect rows, exit status, and source locations match exactly; a body-only edit demonstrably visits only changed/unsupported bodies in the paired passes; and edits to a dependency cause all required affected call checks to rerun. The codegen MVP additionally requires equivalent executable behavior and a valid verifier result after cached fragments are restored.
