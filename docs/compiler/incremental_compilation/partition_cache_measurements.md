# Partition cache and code generation measurements (2026-10-27 to 2026-10-28)

## Chunked semantic dispatcher codegen (2026-10-27)

The 221-pass dispatcher now routes through ten helpers, each owning a contiguous
range of 24 pass IDs (the final range is shorter). The generator audit verifies
that each existing ID and call remains covered exactly once, and the generated
file round-trips byte-for-byte. Its 96 Python generator tests pass; the audit
reports 146 parallel-eligible and 75 serialized passes. A Stage0 semantic compile
also removed the two new dispatcher-call effect warnings after the wrapper and
both call sites declared the helper's Unsafe requirements.

For a source-to-source comparison, both the current `main` dispatcher and the
chunked version compiled `src/driver/elisac.elisa` at O0 with native object cache
disabled, persistent analysis cache enabled, and the retained server disabled.
Across two runs per version, the `ir+partitions` phase median fell from 5.691 s on
`main` to 5.064 s with chunking (11.0%). Each build emitted 96 native partitions;
the median total native time was effectively unchanged (14.095 s vs. 14.316 s),
so the observed difference is in IR and partition preparation. The complete CLI
wall times are not used as the comparison because the restored analysis snapshot
replayed different source deltas for the two versions.

Both compiled self-host binaries linked and emitted the same 109-byte interface
for `test/breadth/fixture_programs/parallel_range_fixture.elisa` (SHA-256
`ad580dc7737ebf528a22917fc4e9ff7428f31e6f07c1ad9c7b336535591fefe9`). This
qualifies the measured O0 phase gain and that semantic fixture only; it does not
qualify all pass combinations, O3 output quality, edit-to-executable latency, or
the 30-second cold-build target.

## Persistent partition cache on a current-source O0 body edit (2026-10-27)

The first current-source edit comparison used four fresh Core CLI processes in
two reversed-order pairs. The Stage1 tree was clean at
`59f1c081275585d0300285691f7ff5e5eadde149`.
The Core CLI binary SHA-256 was
`a3419e7303a1eae76a349633faf8cdc5b02a7697e41235deb91e8a87654316e3`; its Go
build metadata records VCS revision `eb16f6a2eac9091803eee04eb10ce51ba85c3727`
and `vcs.modified=true`, so the binary hash, rather than a clean-source claim,
pins the measured compiler. Every command had an external 28.5-second timeout,
used `-O0 -emit obj` on `src/driver/elisac.elisa`, restored semantic state from
one persistent disk cache, and ran with an empty retained-server setting. The
whole-object cache was bypassed with timing/debug observers; native partition
caching was enabled for the warm runs and disabled for the comparison runs.
`ELISACORE_PARALLEL_IR=1` and 96 object partitions were held constant.

The edit changed `emit_ast_annotation_private` in
`src/driver/ast_summary/elisac_emit_ast_decl.elisa` from `name.len >= 2` to the equivalent
`name.len > 1`. Each process reported one changed declaration and a fast semantic
update (739–780 ms). The two cached runs took 14.779 s and 14.385 s; the two
cache-disabled runs took 15.920 s and 15.795 s. Their medians were 14.582 s and
15.858 s respectively, a 1.276 s (8.0%) reduction in this two-pair sample.
Native emission dropped from 45 and 43 partitions in the cache-disabled runs to
one partition on the first cached edit and zero on the next, after that changed
partition had been stored. Both paths produced the same 33,117,088-byte object
(SHA-256 `52b800ed780f081f5d1ed786c9de3088b96c7d5b149ac83c6907125115010005`)
and the same 29,468 warning/error lines.

The whole edit still took about 14.6 seconds. IR generation alone was 8.6–8.8 s;
the partition cache avoids native emission but does not avoid generating the
current module IR. This is a correctness-qualified cache hit and a small
measured wall-time reduction, not qualification of the 2-second body-edit target.
More samples and reuse before whole-module IR generation remain necessary.

## Partition-local parallel-for workers on a current-source edit (2026-10-28)

Core commit `336081e5e2b2728974dd531b8bb5849590809919` gives O0 partitioned IR
generation a safe local identity for each generated parallel-for chunk, worker,
and chunk-specific `pool_submit1` specialization. The generated submit
specialization is emitted privately in the same module as its caller. Previously,
parallel-for lowering marked that partition unsafe, causing the IR-partitioned
attempt to fall back to whole-module lowering.

The focused Go verification passed under the 28-second outer limit:

```
go test ./src/backend -run '^(TestPartitionedParallelWorkerUsesPartitionLocalIdentity|TestPartitionedParallelWorkerRuntimeMatchesSerial|TestGenerateLLVMIRLowersParallelForOverFrozenPackedStoreForIndexSOA|TestPartitionedDistinctLambdaBodies|TestPartitionedGenericLambdaAcrossPartitions)$' -count=1 -timeout=23s
```

The regression checks that the worker and submit specialization are private
definitions in the owning partition, verifies the LLVM module, and emits both
IR partitions. A second fixture runs the generated worker callback and returns
the same status (`9`) after partitioned and serial compilation. The packed-store
parallel-for lowering control, distinct lambda identities, and generic lambda
partition tests also passed.

The Stage1 tree was clean at
`46925506e08ebdc6134dd7fc4c454c0e1fb90f09`. I built a Core CLI with SHA-256
`466c3249a84100df724409a07b4608014c47c3aca611430048e4c95b38a64bd6`; build
metadata records Core revision `bb7b6bd181d0c61f7fb01e74df30f81362d544b1`
and `vcs.modified=true` because the binary also includes diagnostic-only local
work. The commit above pins the parallel-for change, while the binary hash pins
the exact compiler used for measurement. A fresh 696,852,126-byte analysis
snapshot was seeded for that binary through resumable compiler processes. Each
compiler invocation had an external 28.5-second process-group timeout, used
`-O0 -emit obj`, kept `ELISACORE_RETAINED_SERVER` empty, enabled persistent
analysis and object partition caches, bypassed whole-object replay with
`ELISACORE_BUILD_TIMING=1`, and held 96 object partitions constant.

Three reversed-order comparisons used the same one-body edit in
`emit_ast_annotation_private` (`name.len >= 2` to equivalent `name.len > 1`).
Every request reported `analysis-disk update changed=1 fast=true` in 731–751 ms.
The partitioned object phase plus merge was 4.087, 3.974, and 4.002 seconds;
the whole-module IR phase plus native partitions and merge was 10.065, 9.915,
and 10.114 seconds. Their medians were 4.002 and 10.065 seconds, a 60.2%
reduction in the measured object-backend phase. The first changed partitioned
build emitted one native partition (178 ms); the next two emitted none. The
whole-module route still lowered the full module on every edit.

In the third fresh-process pair, total compiler wall time was 6.186 seconds for
partitioned IR and 12.322 seconds for whole-module IR. Both produced an object
successfully; the partitioned object hash was
`f99c0b19df095de0198257765bae32376b48180f790cd7917c779cd42015b95c`, while
the whole-module object hash was
`52b800ed780f081f5d1ed786c9de3088b96c7d5b149ac83c6907125115010005`. The
hashes differ because the partitioned path generates private, partition-named
helpers. The two paths emitted exactly the same 29,468 warning/error lines. The
runtime parity check covers the dedicated parallel-for fixture; the full
self-host object was not linked and run in this measurement.

This change brings this O0 body edit below 10 seconds in the measured setup, but
does not meet the 2-second body-edit target. It also does not qualify O3,
signatures, contracts, major edits, exact-repeat latency, or the full linked
self-host gate. Those remain part of the active target.

## macOS GC target for partitioned body edits (2026-10-28)

After `fe66d2c3`, the Core CLI's default macOS Go GC target was 300; an explicit
`GOGC` value still overrides it. This follows two reversed-order pairs on the
same M5 Mac, with 24 GiB installed RAM and the existing 60%-of-RAM soft heap
limit. Each fresh process compiled `src/driver/elisac.elisa` with `-O0 -emit
obj`, an empty retained-server setting, the same persistent analysis and native
partition caches, whole-object replay bypassed for timing, and 96 O0 IR
partitions. The only measured change was `GOGC=100` versus `GOGC=300`; the
single function-body edit was the equivalent `name.len >= 2` to `name.len > 1`
change in `emit_ast_annotation_private`. The restored analysis state was
696,852,126 bytes; both edits reported `changed=1`, `fast=true` (746–764 ms).

Median CLI wall time fell from 6.543 s at 100 to 5.478 s at 300 (16.3%). The
partitioned backend phase plus merge fell from 4.299 s to 3.141 s (26.9%). No
native partitions needed emission in these already-warm runs. Both settings
produced the same object SHA-256
`f99c0b19df095de0198257765bae32376b48180f790cd7917c779cd42015b95c` and the
same 29,468 warning/error lines. A sampled peak-RSS pair was 5,314 MiB at 100
and 5,329 MiB at 300. The tracked binary used for these runs had SHA-256
`466c3249a84100df724409a07b4608014c47c3aca611430048e4c95b38a64bd6`; it was
invoked with explicit `GOGC=100` and `GOGC=300`, which match the old and new
runtime settings. The Core unit tests for platform selection and explicit
override passed.

This is a measured macOS O0 body-edit improvement on a warm disk cache. It does
not qualify other platforms, O3, other edit classes, cold-build time, or the
full linked self-host gate, and does not change the 2-second target status.

Follow-up controls used the same edit and warm cache. With Go's default 10
workers at `GOGC=300`, backend medians were 3.14 s. Setting `GOMAXPROCS=8`
gave 3.305 and 3.500 s; setting it to 4 gave 4.015 and 4.111 s. `GOGC=400`
measured 5.478 s total and 3.152 s in the backend, essentially even with 300;
`GOGC=600` measured 6.017 s total and 3.711 s in the backend. All output
objects had the same hash as the edit above. At the time, these controls showed
no further gain, and the default remained 10 workers and `GOGC=300` on this host.
Oversubscribing did not help either: 12 workers measured 3.152 s in the backend
and 5.451 s total; 16 workers measured 3.207 s and 5.637 s. Their object hashes
also matched.

After `fe66d2c3`, the commit hook rebuilt Core as binary SHA-256
`00928e5510688dca9f2c6d9032ee346cf2f8ee3988508977abfca98d5fd577ba`. With
`GOGC` and `GOMEMLIMIT` unset, that binary compiled
`test/breadth/fixture_programs/parallel_range_fixture.elisa` at O3 in 0.617 s, producing the
same object SHA-256 (`be9e456b68d90c9c7878d422d68e0bb549f92dc0c029b9af688d0c18ad30c865`)
as the previous binary with explicit `GOGC=100` and `GOGC=300`; all three runs
had zero diagnostics. This is an output-preservation smoke test, not full O3
self-host quality qualification.

A later Core change, `ab0d0a6c`, raised the macOS default from `GOGC=300` to
`GOGC=500`. Three fresh-process, source-matched warm O0 body-edit runs measured
median CLI time of 4.92 s at 500 versus 5.39 s at 300, and partition/backend
time of 2.55 s versus 3.10 s. The runs produced identical object bytes and
diagnostics. Peak RSS increased by 68 MiB and stayed under the existing
60%-of-RAM soft limit. This demonstrates a gain for macOS/M5 warm O0 body edits;
it does not qualify cold builds, O3, other platforms, or the linked self-host
gate.


## Fresh-process object hits and contract edits (2026-10-28)

I also checked the ordinary CLI path with the retained server disabled. The
Stage1 source tree was clean at `10897143b6d8`; the Core binary was
`/tmp/elisacore-parallel-local`, SHA-256
`466c3249a84100df724409a07b4608014c47c3aca611430048e4c95b38a64bd6`, whose
build metadata records Core revision `bb7b6bd181d0c61f7fb01e74df30f81362d544b1`
and `vcs.modified=true`. Each fresh process used `-O0 -emit obj`, persistent
analysis and object caches under `/tmp/elisa-parallel-local-qualification/cache`,
96 IR partitions, `GOGC=300`, and an empty `ELISACORE_RETAINED_SERVER`. The
ordinary-path measurements left analysis-debug, build-timing, and profile
observers unset; each compiler process had an external 28.5-second timeout.

For the exact unchanged source, the initial cache-populating compile took
3.886 s. Two subsequent fresh-process whole-object hits took 0.260 s and
0.244 s; the latter emitted an explicit `build-object hit` status. They restored
the same 33,121,480-byte object (SHA-256
`fbe43b81a0b879eea30991122237bddb1fd9cb69b3cb6acaf302ba0fd43f3575`) and
replayed the same 29,468 warnings with zero errors. This qualifies the 0.5-second
unchanged-object target for this O0 command and cache state. The hit still reads
and expands the input, validates cache identities and artifacts, and replays the
diagnostic transcript; it does not depend on a retained server.

For a contract-edit miss, I reordered the equivalent conjuncts in the
`previous_scan_index` precondition in
`src/semantic/ownership/affine/linear_exit_leak_policy.elisa`. The fresh-process compile took
8.296 s and stored a new whole-object entry; the next fresh-process invocation
reported a cache hit in 0.258 s. Both emitted 29,468 warnings, zero errors, and
the warning lines matched byte-for-byte. The original and edited object hashes
were respectively `fbe43b81a0b879eea30991122237bddb1fd9cb69b3cb6acaf302ba0fd43f3575`
and `29411e900d231da4cd2f268ea4d55d647b76c95444a426e613aa3c1000efdfbf`;
this timing exercise did not link or run either full self-host object. The
first contract-edit compile exceeds the 3-second target, so contract invalidation
and code generation remain optimization work. Exact object replay is qualified
only for the tested O0 command; O3 and broader edit classes remain open.

## Self-host lexer token reservation (2026-10-28)

Core commit `ab140d584154` changes `sourceTokenCapacityDivisor` from 5 to 7 for
fresh source tokenization. Two Go allocation profiles each tokenized the same
Stage1 `src/driver/elisac.elisa` body-edit input exactly once. The flat
`alloc_space` attributed to the initial token-slice allocation fell from
516.04 MB to 368.60 MB (147.44 MB, 28.6%). The old and new Core CLI binary
SHA-256 values were respectively
`0c530734b732164dc7e8ce18efcd47a8c45cd0cf97e816a634b94b972d6cf79c` and
`ec79663dc989d7ff606a2ce96435a5f768227aacea6c240f6145086d020fc9ea`. The lexer
package tests passed.

The new binary completed a full O0 self-host object compile with the retained
server disabled and disk state enabled. The emitted object matched the previous
binary byte-for-byte (SHA-256
`d033c45a0479dfbbf211d3277a4c8b46ab816aeda4a9ebd326110344da34382b`); all
29,468 diagnostic lines also matched exactly, with zero errors. Because the new
compiler identity required analysis-state bootstrap, that qualification resumed
from disk checkpoints; it does not establish a one-shot cold-build time below
30 seconds. A subsequent fresh-process warm body edit took 5.487 seconds
(analysis restore 1.130 seconds, update 0.737 seconds, partitioned backend
3.066 seconds). This is not a latency improvement claim; the 2-second body-edit
target remains unmet.

Core commit `287534c6` also memory-maps the immutable `.src` baseline sidecar
while checking whether a restore looks like a body edit. The previous profile
attributed 24.81 MB to that read path; the mapped path no longer appeared as an
allocating function, and `os.readFileContents` fell from 50.88 MB to 27.54 MB
in the sampled compiler invocation. The reverse body edit kept the previous
object SHA-256 `131d262e69349611e960f6674c618bf2e98cd050cd0068fcb4b2be63a882794b`
and identical 29,468 diagnostic lines. Three unprofiled warm runs took
5.321–5.593 seconds, so this allocation reduction does not establish a wall-time
improvement.

## Exact partition-cache hits skip redundant LLVM verification (2026-10-28)

Core commit `8fa84af7` moves the ordinary partition verifier past finalization
and the exact-bitcode object-cache lookup. A miss still verifies the finalized
module before native emission and cache publication. A hit reuses an object
whose exact bitcode already passed that check when it was cached. Unsafe-helper
and finalization declines retain verification, as do nonpartition and
specialization paths.

The focused test populated the disk cache in one session, loaded the exact entry
in a fresh session, and observed zero verifier calls on that hit. A source edit
missed the cache and observed one verifier call before emission. The exact-hit
object matched the original bytes. This and the neighboring partition disk
cache, partial-reuse/native-parity, and declaration-worklist tests passed; the
Core compiler also built.

I then measured three fresh-process Stage1 O0 body edits with the committed
Stage0 binary (SHA-256
`1798c945b07024656ab8d7495c38388f9009644aaa416496aea4dc00c11f0054`), no
retained server, persistent analysis and partition caches, `GOGC=300`, 96
partitions, and whole-object replay bypassed for timing. Each invocation
restored the 697,022,113-byte state in 1.089–1.120 s, updated one body in
733–756 ms, and reused all partition objects without native emission. Total
times were 5.44, 5.48, and 5.51 s; partitioned backend times were 3.214–3.234 s.
All three objects matched SHA-256
`d033c45a0479dfbbf211d3277a4c8b46ab816aeda4a9ebd326110344da34382b`, and all
29,468 warning/error lines matched the prior compiler's digest
`df6e44138f7f4f13f94a82481218630a2c40b7465e2ebe4b888eeeae69802b8d`. These
times overlap the prior 5.321–5.593 s range, so the change avoids a verifier
call per exact partition hit but has not demonstrated a wall-time improvement.
The 2-second body-edit target remains unmet; this does not qualify O3 or linked
runtime behavior.

## Stage1 disk-sidecar parity on a fresh O0 product (2026-10-28)

The Stage1 product from source revision
`bab2efd0eb061097b9f6b981c43d04b0cecc30d8` was rebuilt with the current Stage0
binary (SHA-256
`99a6b82b0fb06ebc251d961ca77b77bcf4a67ca367ccd11d750675494b226431`) at
`-O0`. Its Stage1 provenance passes `check-exact`. The bundled runtime object
was then built by that product at `-O2` and has its input stamp.

With `ELISACORE_RETAINED_SERVER` empty, the bounded
`test/parity/incremental_compilation/control_scripts/incremental_ga_cache_control.sh` control passed. It checks cold,
first-cache, warm, body-edit, strict/permissive, forged-sidecar, and corrupt-cache
diagnostic/status parity, as well as direct-call, effect-source, panic-coverage,
and Global-permission skip counters.

A separate fresh-process object probe used 129 scalar functions, changed one
function body, and compiled the edited source with and without
`ELISA_STAGE1_INCREMENTAL_CACHE_DIR`. The cached edit matched 128 of 129
eligible bodies and reported 129 Global-authority walks, 128 effect-source
scans, and 128 panic-coverage walks skipped. Cached and cold edited objects
were byte-identical (SHA-256
`0ab822873172087be4818a26bf99f4ab1995d6100ed10e229315b8126a75cb1b1`); the
diagnostics matched after removing the cache-report line. On this small fixture
the cached invocation took 88 ms versus 72 ms cold, so the result verifies
reuse and parity but shows no wall-time gain. The whole-compiler Stage1 edit,
O3 product, and linked runtime gates remain open; this fixture does not qualify
the 2-second whole-compiler edit target.
