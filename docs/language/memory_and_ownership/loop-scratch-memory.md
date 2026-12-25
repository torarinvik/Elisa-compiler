# Loop scratch allocation: first measured increment

Stage0 already tightens some iteration-local allocations into lazy regions and
resets lazy loop regions between iterations. Stage1 now implements lazy loop
region reuse and a conservative subset of automatic scratch inference.

The inferred subset starts with one fresh, unpinned `darray` of primitive scalar
values. Its remaining statements may push/reserve that array, read scalar elements
or metadata, update existing scalar locals, call proven read-only helpers, copy
scalars into an outer scalar darray, branch, break, or continue. Unproved calls,
aliases, slices, aggregate escapes, extra loop-local declarations, and unrecognized
syntax retain the existing allocation behavior. This is a conservative proof, not
general interprocedural escape analysis.

## Values that calls return

Any other loop body is divided statement by statement
(`src/backend/memory_management/iteration_regions/`). A statement allocates in a region that
is reset after each iteration when nothing it builds can outlive the iteration:

```elisa
for round in 0..<rounds |total, rows|:
    line: darray[i64] = render(round)     # freed when the iteration ends
    total <- total + total_of(line)
    row: darray[i64] = render(round + 1)  # pushed below, so it lives as long as `rows`
    rows.push(row)
```

A statement keeps the region that was active before the loop when it could pass storage on:
by assigning or pushing it to something outside the loop, returning it, or handing it to a
function that may store it, write a global, or is foreign. Every local such a statement
mentions keeps that region too. So does anything the analysis does not model, such as
dictionaries and calls to generic functions. Blocks with their own cleanup or region
(`defer`, `region`, `nursery`, ...) switch it off for the whole loop.

A call that can fail is divided like any other, with `try`, with `try ... else` and with
`get ... else`. An error that leaves the loop has what it refers to copied out first, so only an
error set whose values have no copy (a dictionary, a view) keeps such calls where they were.

What the arms of a `match` or a `catch` build ends with the round too, also in an arm that takes an
error. The value of an arm that refers to memory may not leave the round.

An accumulator that takes a new value each round still grows until the function returns:
`sum <- sum + next` on a type that holds an array keeps every old sum. Update such a value in
place instead. Memory used by a `while` condition is not reset either.

`ELISA_DISABLE_MEMORY_ITERATION=1` switches the analysis off, for comparisons.

A retained arena carrier is initialized once in the function entry. Scope exits
reset it after user defers; function exits release it. Tests cover normal exit,
break, continue, early return, skipped loops, nested regions, void fallthrough,
and loops inside deferred bodies. Explicit-capacity regions retain their existing
allocation policy. Reset retains capacity; this change does not add adaptive
trimming or promise to return pages to the OS each iteration.

Profiling also exposed a scalar-trace ABI declaration with its arguments in the
wrong order. The declaration now matches the emitter and elisa-profiler collector.
The profiler's existing lifecycle records and OS peak RSS suffice for this
measurement; no live-byte or leak inference is made from raw event sizes.

Self-host validation additionally exposed an existing region-checker false positive:
a known container's count/capacity metadata is a scalar copy, not a borrow of its
backing. Metadata type resolution now recognizes these fields on known containers,
while user-defined fields with the same spelling retain ordinary lifetime checks.

## Reproduction

```
bash test/parity/regions_and_memory/automatic_memory/loop_region_reuse_smoke.sh
bash test/parity/regions_and_memory/automatic_memory/profile_loop_regions.sh BEFORE_BINARY AFTER_BINARY OUTPUT_DIRECTORY
```

Set `ELISA_STAGE1_BIN` for the runtime smoke and `ELISA_PROFILER` if the profiler
is not in the sibling `elisa-profiler` checkout. The comparison uses one runtime
object, identical source for each pair, target optimization `-O2`, one warmup,
and five measured repetitions. It rejects event loss and unsuccessful target runs.
`summary.json` records event counts and medians. Source/compiler/runtime identities
and host provenance remain in the native profiler captures.

The baseline is compiler commit `9791a8e1` with only the trace ABI repair, so that
both versions can be profiled. These synthetic fixtures allocate 200 temporary
4096-element i64 arrays; they demonstrate allocation policy, not an application-wide
speedup. Region-create events are runtime lifecycle operations, not an mmap census:
the allocator can satisfy them from its cache. Allocation request counts stay at
200 in both versions.

## Measurement on 2026-09-14 (Apple arm64 host)

| Fixture | Before | After |
| --- | ---: | ---: |
| Explicit region: create events per run | 200 | 1 |
| Explicit region: reset events per run | 0 | 200 |
| Inferred region: create events per run | 7 | 1 |
| Inferred region: reset events per run | 0 | 200 |
| Inferred region: median peak RSS | 8,323,072 bytes | 1,769,472 bytes |

The inferred fixture uses about 79% less peak RSS. All five measured repetitions
per configuration completed with exit 0 and no capture/event loss.

Full instrumentation adds reset records: the inferred fixture's median CPU time
increased from 5.699 to 8.363 ms. Treat that as instrumented execution cost, not as
a production slowdown. An uninstrumented control calls the same 200-iteration
batch 200 times. Across seven alternating before/after repetitions after warmup,
median CPU time was 15.017 ms before and 4.212 ms after; median wall time was
22.330 and 7.593 ms. Background compiler activity was present on the host, so these
short timing samples are indicative, not a stable performance ratchet. The memory
and event-count result is the stronger evidence. The final compiler emits a
byte-identical object for the timing workload to the measured candidate.

Reproduce the control with:

```
bash test/parity/regions_and_memory/automatic_memory/time_loop_regions.sh BEFORE_BINARY AFTER_BINARY OUTPUT_DIRECTORY
```

Local raw captures and summary: `build/loop-memory-20260914/`. These ignored build
artifacts preserve profiler provenance and loss accounting. The runtime smoke
checks scalar inference, early exits/deferred reads, proved borrowed calls, fallback on mutation/overloads
and outer growth, metadata copy-out, and trace compilation. A negative user-defined
`count` field test preserves stage1's baseline rejection; stage0 currently accepts
that separate unsafe escape, so it is not used as a negative oracle there.


## Initial loop-reuse validation

- The focused runtime smoke passes against stage0 and the candidate stage1.
- Fifteen targeted differential corpus workers report MATCH, with zero mismatches
  and zero declines (loops, regions, drops, protocol dispatch, and the original
  module-nested UFCS cases).
- Profiler runs have zero dropped events; their target results remain exit 0.
- The normal optimized stage0-seeded build and runtime build succeed. The installed
  `bin/elisac-stage1` passes the runtime smoke and emits byte-identical objects to
  the profiled candidate for both traced and uninstrumented benchmark inputs.
- At the initial loop-reuse revision, self-hosting was blocked by `easm_verify_file`, `easm_emit_export`, and
  `easm_join_into`. After the metadata correction, those were the only reported
  backend declines. The baseline compiler produces the same three declines when
  its earlier metadata false positive is bypassed for diagnosis only. No gate was
  disabled for candidate validation and no ratchet was changed.

The whole differential corpus and bootstrap fixpoint are not claimed as passing.
Diagnostic logs are saved with the local profile artifacts.

## Direct-call lifetime summaries

Stage1 now records a conservative, reusable function fact before emitting bodies:
`FnTable.scratch_readonly` means a direct helper reads its borrowed scalar array
without retaining it and returns a scalar. Facts start unknown and propagate to a
fixed point, so forward references and chains of proven helpers work. Recursive
cycles remain unknown.

The initial proof accepted a uniquely named global function with one borrowed
scalar-darray parameter and one return statement. Its return expression may use
scalar literals, element reads, count/capacity, scalar operators, and other proven
helpers. Unknown expressions, globals, mutations, multi-statement bodies, decorated
functions, externs, error returns, and overload ambiguity prevent a proof. Generic
instantiations appended after the analysis have no summary. Calls must be direct,
unlabelled, and pass the loop-local array; local callee shadowing prevents inference.

The loop emitter uses this fact to admit calls such as `first(&xs)` in scalar
expressions while keeping the existing reset/free and exit cleanup rules. This is
an initial interprocedural subset, not general escape analysis: helpers with local
reduction loops and functions returning borrowed views still retain the original
allocation behavior. Missing proof never means permission to reclaim memory.

The smoke gate checks runtime parity with stage0, requires scratch lowering for
simple and transitive helper calls, and requires fallback for mutation, overloads,
and outer-container growth. `test/bench/loop_region_helpers.elisa` and the extended
`test/parity/regions_and_memory/automatic_memory/profile_loop_regions.sh` measure the new case with elisa-profiler.

Measured helper-call workload (five full-trace repetitions, one warmup; same source
and pinned runtime): median peak RSS 8,323,072 → 1,769,472 bytes (about 79% lower).
Each run still performs 200 allocation requests. Backing creation events fall from
7 to 1, and reset events rise from 0 to 200. All runs return zero with complete
captures and zero dropped events. The candidate also frees its unused ambient
carrier, so free-call counts are not counts of physical backing allocations.

Full-trace CPU rises from 5.915 to 8.849 ms because the reset events add observer
work. The uninstrumented helper control (200 batches, seven alternating samples
after warmup) instead measures median CPU 14.171 → 3.823 ms and wall time
20.780 → 9.586 ms. Other builds were active: these timings are indicative, not a
performance ratchet. Raw captures and summaries are under
`build/lifetime-summaries-20260914/` (ignored build artifacts).

The helper benchmark places `main` before its helper in both versions. The previous
compiler rejects the reverse order with an invalid cross-function debug location
under full tracing; this separate debug-info defect is not a memory optimization.


The lifetime-summary revision also fixes named region activation: `in r:` now
selects the hidden caller arena for a declared `@r`, instead of requiring an Arena
local. It borrows that arena and preserves outer-container growth bookkeeping.
This removes the three EASM declines recorded above. The two-output region fixture
matches stage0 at runtime; emitted IR routes the outputs to distinct hidden slots.

Validation for this revision: both the stage0-seeded candidate and its self-hosted
gen2 pass all nine loop/region runtime fixtures, positive and negative inference IR
checks, and the 8/8 EASM command smoke. `self_host_gen2.sh` completes successfully.
The final seed emits a byte-identical traced helper benchmark object to the
profiled candidate. No full corpus or multi-generation bootstrap fixpoint is
claimed; no gate was bypassed or ratchet changed. This increment was committed as
`e58764ee`.


## Broader helper bodies and surviving scalar outputs

The next increment proves explicitly typed scalar locals, local assignments,
conditionals, scalar conditional expressions, array/range `for` loops, `while`
loops, and ordinary break/continue. The parser's capture-header block wrappers are
checked recursively with lexical scope restoration. Read-only helper chains still
reach a fixed point; recursion without a proof stays unknown. Names cannot shadow
the borrowed parameter or another active local in this subset. References,
aggregate locals, writes through arrays/fields, and writes to globals are rejected.
Module-qualified, overloaded, generic, and multi-parameter helper summaries remain
future work.

An outer scalar darray may now receive `out.push(sum_values(&xs))`: only the scalar
result survives. Existing growth routing allocates `out` in its declaration arena,
while `xs` resets each iteration. Tests validate every output after repeated growth
and after scratch cleanup. This does not yet infer split lifetimes for returned
strings, views, or aggregate results.

Set `ELISA_EXPLAIN_MEMORY=1` when compiling to print opt-in memory explanations to
stdout. Helper records identify the declaration line and either its proven summary
or the blocking operation; loop records report scratch reuse or fallback. Included
sources currently use the backend's expanded-unit line numbers. Normal compilation
is silent. For example:

```
ELISA_EXPLAIN_MEMORY=1 bin/elisac-stage1 -emit obj -o /tmp/reduction.o \
  test/differential/cases/loop_scratch_memory/loop_scratch_summary_reduction.elisa
```

Across five complete elisa-profiler captures, the reduction case falls from
8,323,072 to 1,802,240 median peak RSS bytes; the surviving-output case falls from
8,323,072 to 1,785,856. Both perform 200 scratch resets. Allocation requests remain
200 and 201 respectively; the output workload keeps a separate output allocation.
There are zero dropped events. Full tracing adds reset observer work and increases
CPU time, so the uninstrumented reduction control is also recorded: median CPU
17.193 → 5.233 ms and wall time 27.105 → 11.600 ms. The host was running other builds;
timings are indicative, not a ratchet. Artifacts are in
`build/memory-reductions-20260914/`.

Real-parser profiling is reproducible with `test/parity/regions_and_memory/automatic_memory/profile_parser_memory.sh
COMPILER OUTPUT_DIRECTORY [SOURCE_INPUT] [MODE]` (default mode: `sample`). The earlier compiler rejects its traced
build because function prologues inherit the previous function's debug location.
The new emitter establishes a function-local fallback location, preserves statement
locations while hoisting allocas, and uses exact declaration identities for DWARF
overloads. Stripped runtime/collector bodies also lose their definition-only debug
metadata. The regression tests use `-g` and `-ftrace`, link and execute the result,
and require distinct debug attachments for both overloads.


The real parser harness produces byte-identical uninstrumented `-O2` objects before
and after the new lifetime inference. There is consequently no claimed parser
speedup from this subset. It parses `codegen_locals.elisa` with zero errors (1,531
tokens, one top-level declaration), and the elisa-ui text-measurement/layout source
with zero errors (472 tokens, four top-level declarations). Profiling the latter is
a parser workload over UI source, not a measurement of the running UI application.


The repaired self-hosted compiler records complete sample-mode parser captures
with zero dropped events: median peak RSS 2,834,432 bytes on compiler source and
2,490,368 on UI source. These are instrumentation-mode measurements, not evidence
of an inference speedup or allocation-site attribution. The native profiler itself
needed no source changes; the blockers were malformed compiler debug metadata.

A full detailed parser capture is also complete and lossless: 636 allocation calls,
23 in-place reallocations, and 27 moving reallocations (686 requests). Their
requested sizes sum to 456,640 bytes; this sum includes reallocations and is not
live memory. There is one backing-region creation. Empty/lazy carrier cleanup
accounts for many free calls, so free-call counts do not imply OS allocations.
This input does not reproduce loop-region accumulation; the new synthetic wins
must not be generalized to parser throughput. `parser-full.html` and
`parser-allocation-summary.json` preserve the evidence for further work.

Final validation: the installed optimized stage0-seeded product and the latest
self-hosted build pass all 13 paired stage0/stage1 runtime cases, positive/fallback
inference checks, explanation assertions, debug-prologue execution, and overload
DWARF checks. Both pass the 8/8 EASM command smoke. Self-host rebuilds succeed, and
the installed compiler records a complete, zero-loss real-parser profile. Its
non-DWARF traced reduction/output objects are byte-identical to the profiled
candidate. No full corpus or bootstrap fixpoint is claimed, and no ratchet changed.
The broader-proof and profiling fixes are uncommitted.

## Module helpers, scalar parameters, and allocation sites (2026-09-14)

The summary proof now accepts a single borrowed scalar darray at any parameter
position, accompanied by scalar value parameters. It analyzes the scalar
parameters as locals and checks every call argument. Module-qualified calls and
bare calls within the same module participate in the fixed-point proof. Names
must still be unique across the declaration tree and function table; overloads,
generics, UFCS spelling, additional reference parameters, and aggregate results
remain conservative. This is namespace helper support, not a general method
or ownership proof.

`loop_scratch_summary_module` covers a module-qualified, transitive helper with
scalar arguments on both sides of its borrow. `loop_scratch_summary_multi_mutation`
checks that an additional mutable reference prevents inference. The seed and
self-hosted compilers pass all 15 paired runtime cases plus positive/fallback IR
checks. The self-host rebuild succeeds. No corpus ratchet was changed.

The corresponding `loop_region_module` benchmark performs 200 iterations with a
32 KiB temporary buffer. Five full-mode elisa-profiler repetitions per version,
with one warmup, produced complete captures with zero drops:

| Measurement | Before | After |
| --- | ---: | ---: |
| Peak logical live allocation | 6,553,600 B | 32,768 B |
| Peak observed backing capacity | 7,340,032 B | 1,048,576 B |
| Median peak RSS | 8,323,072 B | 1,966,080 B |
| Allocation requests | 200 | 200 |
| Region resets | 0 | 200 |

The allocation traffic is unchanged; its lifetime is shorter. The 99.5% logical
live-byte reduction is reconstructed from ordered runtime events, not inferred
from RSS. RSS is a separate full-instrumentation observation on this host; no
precise timing speedup is claimed. After a reset the scratch arena retains 1 MiB
of backing capacity for reuse. Function exit releases it.

Artifacts are in `build/memory-sites-20260914/`: `summary.json`, the paired module
captures, `module/{before,after}-sites.json`, `parser-final/parser.json`, and
`parser-sites.json`. The profiler's `scripts/analyze-allocation-sites.py` produces
the site/lifetime analysis, while its native HTML report provides a source-site
traffic table with retained caller context. Unsupported lifecycle operations
(adoption, trim, rewind) explicitly disable reconstructed lifetime metrics;
raw observations and traffic remain available.

### Next real workload: tokenization and parsing

The real parser was profiled on `src/backend/codegen_locals.elisa` for five
complete, zero-loss full-mode repetitions. Its first repetition reconstructed
300,968 B peak logical live allocation and 1 MiB observed backing capacity. This
is a baseline measurement, not a claimed parser optimization.

Allocation attribution now identifies both the lexer token-buffer growth and
`result.extend(lexer.machine_tokens)` in `src/lexer/lexer_tokens.elisa`. The latter
copies the completed buffer immediately before returning it. This is the next
concrete aggregate-ownership target: prove when the finished field can transfer
to the result, and separately prove which lexer/parser state can be reclaimed
while the returned tokens/AST remain alive. Source-backed string views must keep
the input alive. Region reset must never substitute for that field-level proof.

Several approximately 37 KiB allocation requests also occur at parser
construction and expression/statement returns. Their observed source sites are
now known, but their causes and escape relationships still need investigation;
no stack promotion or early reclamation has been applied to them.

Final product check: the optimized compiler and native profiler have been rebuilt
and installed. The installed compiler passes the 15-case runtime/IR smoke and a
fresh full-mode module benchmark capture confirms the 32 KiB logical-live peak.
The profiler passes collector content/trace-buffer/identity tests, allocation-site
thread and truncation tests, ASan/UBSan collector checks, protocol recovery and
offline round-trip tests, lifetime-analysis tests, and the generated HTML
controller test with adjacent uint64 identities above JavaScript's safe range.
Changes in both repositories remain uncommitted.

## Reusing completed lexer buffers (2026-09-14)

The previous compiler/profiler work was committed as compiler `3e0062d6` and
profiler `b1c8616`. Continuing from the measured allocation sites, all three
lexer entry points (`frontend_tokenize_with_length`, expanded-unit tokenization,
and span tokenization) now return `lexer.machine_tokens` directly. They previously
built an empty result array, extended it with every token, and returned the copy.
The existing return-lifetime handling keeps the returned field's allocation alive;
this change does not add a general automatic field-transfer optimization pass.

The returned-buffer runtime test keeps normal, expanded-unit, and span results
alive across 100 further lexer calls in resettable regions. It checks token data,
absolute span offsets, line-directive behavior, EOF, and empty input. Both stage0
and stage1 pass. Token reports from the modified compiler match stage0 byte for
byte on 329 fixtures. A self-host rebuild succeeds; the resulting compiler passes
the returned-buffer test and all 15 existing memory parity cases.

Five before/after full-mode parser captures used the same pinned compiler,
runtime object, input hash, and optimization level. All captures were complete,
with zero drops and successful runtime exits. On `codegen_locals.elisa`:

| Observed allocation measurement | Before | After |
| --- | ---: | ---: |
| Peak logical live bytes | 300,968 | 260,008 |
| Allocation traffic, including positive in-place growth | 322,248 | 278,888 |
| Allocation requests | 636 | 631 |
| Peak observed backing capacity | 1,048,576 | 1,048,576 |

Peak logical live allocation decreased 13.6%; traffic decreased 43,360 bytes
(13.5%). The result-copy allocation site disappeared. The small RSS change is
not treated as a meaningful OS-memory improvement, and no timing improvement is
claimed. The arena still retains the same backing capacity.

Captures and analyses are in `build/token-transfer-20260914/`, including
`summary.json`, `{before,after}/parser.json`, and `{before,after}-sites.json`.
`test/parity/regions_and_memory/automatic_memory/profile_token_transfer.sh COMPILER OUT [INPUT]` reproduces the parser
capture and bounded lifetime analysis for a chosen source revision.

The optimized product was rebuilt and installed, then passed the returned-buffer
lifetime test and all 329 token byte-parity fixtures. Stage0 and stage1 compiled
parser probes also produced byte-identical runtime output on `codegen_locals.elisa`,
`lexer_tokens.elisa`, and elisa-ui's `ui_text_measure_layout.elisa`, all with zero
parse errors. This compares the probes' reported results, not a complete AST dump.
No full-corpus or bootstrap-fixpoint result is claimed.

## Field lifetimes, parser scratch, and speed-first policy (2026-09-14)

Runtime speed is the primary objective. Lower memory use is a secondary benefit,
not a reason to enable a slower allocation strategy. Full-mode allocation captures
explain storage behavior; uninstrumented paired runs decide the speed policy.

The experimental field-splitting pass and automatic scratch-trimming policy have
been removed, including their environment flags. Early field reclamation measured
about 2x slower; trimming demonstrated no speed benefit. Ordinary arena reset,
reuse, and explicit `arena_trim` remain available.

Two allocation-routing details are corrected. Replacing a growable output
reference now records that parameter's caller region. Borrowed scalar references
(such as source bytes) no longer override an explicit allocation scope merely
because they are references; container-carrying references retain their existing
routing. The one-shot `frontend_parse` uses a temporary arena for lexing and keeps
AST construction in the caller's arena, then releases tokens and lexer working
buffers. Source bytes must still outlive the returned AST. This separates tokens
from the AST, not every temporary field within the parser itself.

Inferred loop scratch retains backing for reuse.

Explicit-region creation events now read actual capacity from the runtime header:
a cache hit may supply a block larger than the requested size. The profiler's
bounded allocation-site analysis follows stable header identities through
adoption, rewind, and trim, rejects incomplete/ambiguous evidence, and reports
capacity retained at reuse separately from a transient pre-trim reset total.
These values are not RSS or committed physical pages.

### Reproduction and speed evidence

`test/parity/regions_and_memory/automatic_memory/memory_decisions_smoke.sh` checks output-reference and parser runtime
behavior against stage0, parser arena separation, and cached-capacity events.
`test/parity/regions_and_memory/automatic_memory/profile_memory_decisions.sh COMPILER OUT` captures the lifecycle
workload, including explicit adoption, rewind, and trim.
`test/parity/regions_and_memory/automatic_memory/profile_parser_scratch.sh COMPILER OUT` compares ten surviving ASTs
with shared versus temporary token storage.

`test/parity/regions_and_memory/automatic_memory/benchmark_memory_speed.sh COMPILER OUT` builds ordinary, untraced parser
executables and uses elisa-profiler's `scripts/benchmark-native.py`. Compilation is
excluded; pairs have randomized baseline/candidate order, two warmups, fifteen
measured repetitions, identical output checks, and executable/input hashes.
Each sample records CPU and wall time. The longer workloads repeat batches so
process-launch overhead is not the whole measurement.

Initial median child CPU times on this host, with identical `-O2` target settings
and runtime object:

| Policy/workload | Baseline | Candidate | Decision |
| --- | ---: | ---: | --- |
| Early field reclamation | 220.436 ms | 446.870 ms | Removed: about 2x slower |
| Trim after a spike and small iteration | 22.658 ms | 22.924 ms | Removed: no speed gain shown |
| Same trim policy, steady large iterations | 44.032 ms | 43.193 ms | Within run variation; no speedup claim |
| Temporary parser tokens | 94.953 ms | 95.534 ms | Within run variation; no speedup claim |

The field capture's peak logical live bytes fell from 6,659,072 to 171,008, but
that memory improvement does not override the timing regression. Capture and
timing artifacts live under `build/field-lifetimes-20260914/`; `eager-trim/` and
`parser/` retain superseded experiments, while `final-policies/`, `parser-final/`,
and `speed/` hold the final policy evidence. The earlier parser experiment had
identical allocation metrics because source-reference routing defeated its arena
switch; it is not evidence of an improvement.

A separate 25-pair parser confirmation measured median CPU 84.140 ms versus
83.912 ms (0.9973 candidate/baseline), again consistent with speed neutrality.
The final five-run allocation capture reduced peak logical live bytes from
2,335,728 to 1,931,952 (17.3%) while retaining the same 3 MiB peak observed backing
capacity. Every capture returned 0 and had complete, usable lifetime evidence;
allocation metrics were identical across the five repetitions. This is a memory
bonus without a demonstrated speedup, and no RSS improvement is claimed.

The output-assignment regression also fails with exit 1 under the prior installed
compiler and passes with exit 0 under stage0 and the corrected stage1. Parser
runtime tests inspect surviving names, parameter arrays, statements, and literal
payloads after repeated temporary-arena reuse; an IR check additionally verifies
that token construction and AST construction receive different arenas.

Validation before policy removal: an optimized seed rebuilt the compiler without stage0; that
self-hosted compiler passed the seven paired runtime fixtures in the new smoke
suite, all fifteen existing loop/region runtime fixtures, returned-lexer-buffer
lifetime checks, and 329 byte-identical token fixtures against stage0. The new
suite also passed its proof/fallback IR, default-policy, physical-region reuse,
actual cached-capacity, and distinct parser-arena assertions. The optimized
installed product passed the new suite and 329 token fixtures again, and its
`~/.elisac/elisac-stage1` wrapper executed the output-assignment regression with
exit 0. Profiler collector, lifetime-analysis, and paired-timing tests passed.
No full differential-corpus or bootstrap-fixpoint result is claimed. These source
changes remain uncommitted.

After removing the experimental policies, a fresh optimized seed and runtime were
rebuilt. The compiler rebuilt itself successfully; that self-hosted compiler passed
the two remaining paired lifetime regressions, all fifteen loop/region runtime
fixtures and their IR checks, cached-capacity events, and parser arena separation.
The optimized seed passed all 329 token byte-parity fixtures and was installed with
the rebuilt runtime. Profiler lifetime-analysis and native benchmark tests passed.
The removed policies and flags have no remaining references in source or tests.
No new speed measurement or full-corpus result is claimed for this removal.
