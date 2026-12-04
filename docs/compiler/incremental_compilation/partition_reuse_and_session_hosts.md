# Native partition reuse and session hosts (2026-10-18 to 2026-10-27)

## Native partition reuse (2026-10-18)

Core commit `1cb75ef0d05d` adds bounded in-process native partition reuse to the
compile server's opt-in `mode=obj` path. It still rebuilds and optimizes current
LLVM IR. Exact post-optimization partition bitcode plus resolved target settings
authorize native reuse; a digest alone does not. Native cache entries own no
semantic/LLVM handles. Source filenames provide stable unit identities; anonymous
units and unsupported partition constructs take direct emission. Selective
definition cloning reduces preparation overhead, and short cache/LRU locks allow
independent O0 requests to compile concurrently. Address-significant private
constants have one owner, preserving pointer equality across partitions.

A final source-matched real-server run on the local M5 fixed both paths at eight
partitions/workers. Nine novel constant body edits in 256 integer arithmetic
functions measured HTTP source-to-object medians of 338.24 ms fresh and 280.01 ms
incremental. Four-request warm batches measured 930.60 versus 558.22 ms medians
over five batches: 4.30 versus 7.17 requests/second. Cold incremental was slower
at 576.30 ms. The shared host produced variable timings, including a slower
incremental single-edit sample. These are synthetic O0 measurements, excluding
final executable linking/execution, not self-compiler or project qualification.

A separate synthetic `BenchmarkCompileServerNativeBodyEdit` profile from Core
`cbaa6619` measured 1.20 seconds CPU over 1.78 seconds elapsed; `IncrementalObjectSession.WriteObject`
accounted for 790 ms cumulative. The measured codegen implementation and benchmark harness files
are unchanged through Core `e97b9983`, so the cache-order observation still applies to the current
path. Source order in `llvm_incremental_object.go` confirms the current module is built and
optimized before partition cloning, bitcode serialization, and per-partition cache lookup. The
profile attributes about 250 ms to module build/optimization,
100 ms to partition cloning, 180 ms to bitcode serialization, and 130 ms to target emission;
inclusive Go/native counters overlap and are not disjoint costs. This synthetic sample is not
end-user latency, but it shows why partition reuse alone does not skip frontend, IR construction,
whole-module optimization, or partition serialization.

The backend/server suites, targeted race/concurrency tests, native O0/O2/O3
parity, LLVM boundary guards, debug relocation and anonymous-unit controls pass.
Read-only overlays excluded unrelated loop-proof changes; these checks do not
qualify verifier changes in the shared commit. Matching code and script hashes,
compiler hashes, raw samples and overlay sources are preserved in
`build/verification/incremental-native-final-20261018/` in both repositories.

Instruction-weight shard boundaries and complete declaration inventories remain
sensitive to large body edits or declaration insertion/removal. The reviewed
modulo-divisor ownership scheme can rebucket nearly every function after one
insertion; fixed logical bucket IDs with empty buckets allowed would preserve
placement better, with an ownership-version bump. These workloads need explicit
locality measurements. General semantic
replay, avoiding complete LLVM generation/optimization, persistence, normal CLI
integration and representative edit-to-executable qualification remain required
for the full professional incremental-compilation goal.

## Fresh-process partitioned-submit cache check (2026-10-27)

Core `963744f2` enables the guarded O0 partitioned-submit path for a mutable
pool and a generic permission parameter. The focused
`TestPartitionedStoreCapturingSubmitRuntime` matrix passed all ten serial,
generic, disk-cold/warm, and experimental partitioned cases under the 28-second
outer test limit. Each child compiles, links, and runs the fixture; the retained
server is disabled. `TestPartitionedIRDiskCacheFreshSessions` also passed its
four revisions (20, 20, 21, 20), including a changed body and a revert, with
native-status parity and disk partitions reused by newly created sessions.

Two separate fresh `go test` processes with a shared disk-cache directory and
the retained server disabled confirm the experimental submit fixture emits two
native partition objects on the first invocation and zero on the repeat. Its
internal phase samples were 5 ms partition generation plus 14 ms merge on the
first run, and 2 ms generation plus 14 ms merge on the repeat; both whole test
processes took about 0.4 seconds. This tiny fixture verifies disk reuse and
runtime correctness, but the end-to-end timing is dominated by fixed work and
does not establish a speedup. The full Stage1 self-host build, normal CLI
integration, and representative edit timings remain unqualified.

## Self-host bottleneck review (2026-10-18)

The recorded Stage1 self-host profile puts semantic checking at 46% of samples,
LLVM IR construction at 39%, and O0 object emission at 4% (`docs/history/build-speed-notes.md`).
This sets the work order: semantic-result and body-IR reuse can address the dominant
repeated work; a native-object cache alone cannot. The Core compile-server cache
still helps object-heavy requests, as its source-to-object measurements above show,
but it does not skip frontend analysis or current-module construction.

The older ownership-binding lookup in
[ownership_binding_lookup.elisa](<../../../src/semantic/ownership/binding_flow/ownership_binding_lookup.elisa#L33>)
had a possible hot-path cost: its successful postcondition contained an
existential over all `ref_pos` rows, even when the implementation had selected
a row from the owner bucket. A reduced-shape probe has compiler and source
provenance: its source
`/private/tmp/elisa_exists_value_probe_stage0.elisa` (SHA-256
`893a38fe0418a6d4dd8db0a09386863e75cb8575e02f1d7c6d9aa16da60481ad`) builds
a runtime byte array and evaluates two identical Boolean `exists` expressions.
The receipt-backed Core Stage0 compiler (commit
`294e5f910a27949115af5296e071b57ebdc01659`, binary SHA-256
`191fc072361b79932e26397354e641270e45cb939aaa74fc64242d030b44343b`) emits
two separate loops in the `-O3` IR (SHA-256
`5ed757d3eac5dd2702004101a8f0c3c294accf1db2e5ffe841546abb5ac07b5b`). LLVM
23.1.3 `llc -O3 -mcpu=apple-m5` emits
`/private/tmp/elisa_exists_value_probe_stage0_O3.s` (SHA-256
`cc6ba2f8f10aba9d5dfd800e6fa0e1d20f586fd1b9432767a1668d7215f951c5`) for
`arm64-apple-darwin27.0.0`, with two loops that each perform one byte load and
comparison per visited element; the second loop restarts at the array base.
When a matching byte is at the last position, this reduced positive case reads
and compares up to `2N` bytes. This confirms that the optimizer does not merge
these repeated quantifiers in this reduced value-expression shape. It does not
establish the optimized code shape of the current
`ownership_binding_at_position`. An earlier `assert exists` probe was removed
from emitted IR and is not evidence. The current source returns a `witness_index`
and checks its bounds and exact row with `ownership_lookup_candidate_matches`,
removing the table-wide quantified ensure. The proof fixture mirrors that
selected-row contract and the miss sentinel, but R76 still failed to prove some
lookup postconditions; the fixture and source-bound checker were edited after
that snapshot, so their updated state has not yet passed a compiler gate.

The current lookup still walks a linked list of references for the owner. A
multi-row bucket can therefore take O(k) row visits per lookup; repeated lookups
for k references can remain O(k²) in a large function. This is a source-level
worst-case, not a measured runtime result. No source-matched Stage1 IR or
assembly for the exact lookup has been produced, so emitted cost and the net
effect of the witness result remain unverified. Any future indexing change must
preserve the ambiguity and malformed-row fail-closed behavior.

The local static artifacts are historical and do not match this checkout. The
2026-08-05 `build/s1_driver.ll` has 1,079,457 instructions across 5,020 functions;
`Semantic.check_full` alone contains 492 call sites. The 2026-09-14 Stage1 object
`build/field-lifetimes-20260914/selfhost/elisac_stage1_gen2.o` disassembles to 7,691
arm64 instructions for `Semantic.check_full_into` (451 calls, 205 branches, about
5.5 KiB of stack frame) and 4,457 for `Backend.emit_module_core` (116 calls, 206
branches, about 18 KiB of stack frame). These counts explain why the unoptimized
self-hosted compiler has substantial frontend and IR work, but are not current-tip
timings or a matched IR/assembly pair. The saved August IR also fails to assemble
with the installed LLVM at a typed `insertvalue` mismatch, so it cannot provide a
current assembly comparison. Regenerate a source-matched IR/object pair before
using instruction counts to choose a local code-generation micro-optimization.
An IR emission attempt with the available 2026-10-11 Stage1 product also failed on
current standard-library/backend syntax before code generation, so it cannot refresh
these artifacts.

## Stage1 semantic-session host (2026-10-18)

`elisac-stage1 semantic-session SOURCE` is an opt-in persistent host for the
Stage1 semantic session. Send one `check` line for each saved edit and `quit` to
stop it. Each check rereads the same source path, rebuilds the include graph,
line map, tokens, and AST, and returns `0` for accepted, `1` for rejected, or
`2` for an invalid protocol command on stdout; compiler diagnostics remain on
stderr. The current server opens `request_scratch` around source processing in
`src/driver/elisac_incremental_server.elisa:73-125`, but the parser API and AST
payloads still declare source-backed data in global `@source`
(`src/parser/parser.elisa:93` and `src/parser/ast/ast_nodes.elisa`). Parser names
also use the append-only `@source` `NameStore`. The request wrapper is therefore
an intended lifetime change, not proof that each request’s source, AST, or names
are reclaimed. The exact-source Stage1 seed currently fails its lifetime checks,
and a retained-edit memory control has not qualified reclamation. The host also
keeps a reusable lexer line-map buffer, and an identical map preserves the
lexer’s parsed lookup tables. Every check still rereads and parses the source
before semantic reuse, so cache hits do not avoid frontend work.

The session snapshot copies analyzed bytes and portable facts into session-owned
buffers. Its reviewed representation contains offsets and scalars rather than
borrowed source views. A passing lifetime check must establish that source and
AST views do not escape through semantic publication or diagnostics, and show
which parser/name allocations remain in `@source`. Measure retained session,
line-map, and any process-lived parser capacity across repeated edits.

This first host reuses the existing validated function-fact path for an exact
repeat or a source edit. In the trusted in-process session only, it also reuses
complete self-assignment findings for supported top-level function bodies and
rebinds their target and statement locations against the fresh token stream.
Unsupported bodies and decoded disk snapshots keep the ordinary checker path;
the portable sidecar codec does not serialize these lint facts. The report's
`self_assignment_bodies_scanned` and `self_assignment_bodies_reused` fields count
those per-body scans and reuses separately from authority facts. It still rebuilds
the parse tree for every request. The query graph backs this narrow body-fact path
and also has an opt-in resolver `NameLookup` route at `Expr.Ident` classification;
it does not replay full checker results or reuse LLVM/native artifacts.
It is intentionally tied to one source path and fixed process environment for
its lifetime; launch a fresh host to change compiler options or source identity.
Ordinary CLI compilation remains one-shot. The host control is wired into
`test/parity/incremental_compilation/control_scripts/incremental_prior_key_index_gate.sh` and runs through the Stage1 wrapper.
It checks exact repeats, body edits, error invalidation, self-assignment replay and
fallback, and shifted diagnostic locations. Bash syntax and ShellCheck pass, but the
control still needs a fresh Stage1 run before its runtime assertions qualify the host.

## Stage1 compile-session host (2026-10-18)

`elisac-stage1 compile-session [-emit MODE] [-o OUT] SOURCE` is an opt-in repeated
ordinary source compile host. Send `compile` for each saved edit and `quit` to stop;
each compile writes `0` or `1` to stdout, and compiler diagnostics stay on stderr.
The root path, command-line options, and inherited environment are fixed for the
process. Every request rereads that source and rebuilds its include identity and
line map, so an include or root edit changes the session key and current diagnostics
are rendered against the current source. Request processing is enclosed in
`request_source`, but the parser API ties AST data and source views to program
`@source`; the driver also stores `source_bytes` and generated `expanded` text
there. Parser name storage and synthesized semantic names also use `@source`.
Because these allocations are attached to `@source` rather than `request_source`,
the driver does not establish that ending the request region reclaims them. Whether
the enclosing `@source` region is reclaimed per request or retained by the host
requires runtime/allocator verification; the current controls do not prove either
bounded reclamation or unbounded growth. Reclaiming each parse generation remains
an open lifetime/API question. The compile-session control sends fewer than 32
requests and has no RSS or allocator-growth assertion, so it does not exercise
epoch memory reclamation.

The shared request routine is also used by one-shot `main`; its three normal
semantic-gate callsites receive an explicit session reference. One-shot compilation
uses a disabled session, preserving disk-sidecar behavior. Repeated compilation
uses the retained in-process session for validated function facts and self-assignment
findings, then still runs current semantic checking, LLVM IR generation, optimization,
and artifact emission. The query graph reuses `SourceInput` and
`FunctionBodyFacts` results and, when `ELISA_STAGE1_INCREMENTAL_QUERY_GRAPH=1`, can
cache resolver `NameLookup` classification for `Expr.Ident`. A body hit restores
canonical facts into the current snapshot; a name hit skips the fused classifier's
symbol/member-chain walk for that NameLookup probe. No source-matched retained-edit benchmark
qualifies this graph path yet.
The host does not reuse parse trees, other semantic query kinds, LLVM modules, or
native objects. LLVM object, IR, bitcode, executable, wasm, and Python
extension requests dispose their builder, module, target data, target machine, and
context before the next request. `check` and `edir` return before creating LLVM state.

The first host supports `check`, `obj`, `llvm`, `bc`, `exe`, `wasm`, `pymodule-so`,
and `edir`. It rejects stdout report modes so the status protocol stays readable;
project-target subcommands and `c-archive` are not wired into this session boundary.
The wrapper preserves stdin for this mode and applies its usual process memory guard.
This source change has only had static review so far; no build or runtime control has
qualified it, so it makes no performance claim.

## Fresh-process disk-cache measurements (2026-10-27)

The Core Go compiler's persistent analysis cache was measured separately from the
Stage1 CLI. The compiler was `/tmp/elisac-stage0-active`, Core main revision
`963744f2b903924ff0f10bf2a2bbae8b7ed6d6c7`, SHA-256
`c713b49457634fb8013a47bd7cbdde614180b77c858a316e6ebff2e1bb57ef3e`. The Core
worktree also contained uncommitted diagnostic-only IR-input/source-locator work;
the executable hash pins the tested binary. The deterministic fixture contained
8,192 functions of the form `def fN(x: i64) -> i64: return x + N` and a `main`
calling `f0`. One edit changed `f0` from `return x + 0` to `return x + 1`.
Base and edited source SHA-256 values were respectively
`9645a1cb5e2d3f8a3cdf5c5cf5e2efca3354a303db2a22e8c6fd90148b04b1de` and
`94e6e860227ab47d6f9c4d9b4a01580988adad6b3b6c97a5ebbc8d72a95bfb78`.

Three sequential fresh-process cycles used `-O0 -emit llvm`, a new persistent
analysis-cache directory per cycle, `ELISACORE_ANALYSIS_CACHE=1`,
`ELISACORE_BUILD_CACHE=0`, and an empty `ELISACORE_RETAINED_SERVER`. Every compiler
command had an external 28-second limit. Median wall times were 0.993 s for the
cold baseline that populated the cache, 0.178 s for an unchanged rebuild,
0.244 s for the edited build from the disk snapshot, and 0.403 s for an independent
cold compile of that edited source. The changed build restored a 22.9 MB analysis
snapshot, reported `update changed=1` and `fast=true`, and took about 60 ms in the
semantic update. Across all three cycles, generated LLVM IR matched the cold edit
after normalizing only generated identifiers matching `__([a-z_]+)_[0-9]+`, and
diagnostics matched exactly. This qualifies a medium synthetic LLVM workload; it
does not stand in for the full compiler tree.

The identical three-cycle matrix at `-O3` had median times of 0.975 s cold
baseline, 0.164 s exact repeat, 0.230 s cached body edit, and 0.386 s cold edited
compile. Each cached edit reported `update changed=1` and `fast=true`; generated IR
and diagnostics matched the independent cold compile in all cycles. The timings
show that this analysis-cache path retains the selected optimization level rather
than meeting the edit target by lowering optimization.

Separate Core regressions also passed for the seven-edit fresh-process IR oracle,
fresh-process native execution, and proof retraction after a contract edit:
`go test ./src -run '^(TestAnalysisDiskCacheFreshProcessEditOracle|TestAnalysisDiskCacheFreshProcessNativeExecution|TestAnalysisDiskCacheRetractsProofAfterContractEdit)$' -count=1`
completed in 2.968 s. The edit oracle includes a body change, record-field layout,
contract, effect, overload, and signature edits, and compares each result with a
cold compile.

The Stage1 wrapper's object cache remains opt-in. On a one-function `-O0 -emit obj`
fixture, three exact-repeat cache hits had a 0.566 s median while three uncached
compiles had a 0.317 s median; the cached and uncached object bytes matched. Cache
admission and dependency validation cost more than compiling this small input, so
the default was restored to `ELISA_STAGE1_CACHE=0`/unset. Explicit
`ELISA_STAGE1_CACHE=1` remains available for workloads where a full-source cache hit
has measured value. Symlink output paths bypass the cache so cache-hit publication
preserves the ordinary compiler's output-path behavior.

A separate Stage1 O0 self-host attempt on `src/driver/elisac.elisa` exceeded the
28-second external limit without producing an object. A five-second stack sample
captured 4,202 main-thread samples; 3,917 were in
`frontend_parser_parse_file_with_length`. This points to parsing the whole compiler
source as the next measured bottleneck. No Stage1 whole-tree speedup is claimed by
the synthetic disk-cache result above.

## Full-source O0 disk-partition repeat (2026-10-27)

A later no-server run compiled `src/driver/elisac.elisa` to an O0 object with the
Core partition cache enabled and then disabled, holding source, compiler, flags,
and the warm persistent analysis cache constant. The exact-repeat wall times were
3.835 s with `ELISACORE_BUILD_CACHE=1` and 4.894 s with
`ELISACORE_BUILD_CACHE=0`; this is one pair, not a median. The hit reported
`native 0s x0`; the uncached repeat emitted 96 native partitions, totaling 11.889 s
of native work. Both objects were 33,121,480 bytes with identical SHA-256
`fbe43b81a0b879eea30991122237bddb1fd9cb69b3cb6acaf302ba0fd43f3575`. Both linked
and ran the same Stage1 `-emit ast` smoke fixture successfully with byte-identical
output. The retained server was empty for both runs.

This is a measured 1.06 s (about 22%) reduction for an exact full-source O0 object
repeat, but it remains above the 0.5 s exact-repeat target. The measured tree
contained local, uncommitted 24-pass dispatcher chunking and its effect grants;
this cache-on/cache-off pair does not measure that source change against `main`.
It also does not qualify a body edit, O3 object quality, or a cold build under the
30-second cap. The earlier timed-out attempt above predates this completed run.

With timing and analysis-debug observers removed, the Core whole-object cache
stored this self-host object in 4.080 s and restored it in 0.220 s on the next
fresh process. A further fresh process with `ELISACORE_BUILD_CACHE` unset also
reported a hit in 0.218 s, confirming the default-on behavior. The retained server
was disabled. Populate and hit objects were byte-identical at the SHA-256 above,
and the combined compiler output transcript was byte-identical after removing the
cache status line. This meets the 0.5 s unchanged-object target for this machine
and invocation. It does not accelerate changed-source builds; those still run the
analysis and codegen paths measured below.
