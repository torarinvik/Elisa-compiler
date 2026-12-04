# Stage1 edit timings on Apple M5

Measurements on 2026-11-30 used Stage1 source revision `785e85ad6`, the Stage0
bootstrap, and a new process per build. All timings include the linked executable.
These historical measurements used a 30-second process-group deadline. The current benchmark enforces 10 seconds per invocation, including linking, and stops on timeout.

| Edit | Five wall times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR literal emission, function body | 3.774, 3.667, 3.698, 3.794, 3.681 | 3.698 | 3.794 |
| Python writable-buffer diagnostic, function body | 3.872, 3.774, 3.755, 3.658, 3.745 | 3.755 | 3.872 |
| EDIR program version, shared constant | 4.062, 4.110, 4.015, 4.029, 4.168 | 4.062 | 4.168 |

## Reproduce the measurements

On macOS, run the benchmark from the repository root with a Stage0 executable,
LLVM and a Python interpreter with development headers. Give each run a new
output directory. The benchmark exports the committed Stage1 sources at HEAD
there, so edits in your working tree stay intact.

```sh
python3 test/bench/stage1_edits/measure.py \
  --stage0 /absolute/path/to/elisac \
  --output /tmp/elisa-stage1-edit-measurement
```

Use `--partitions N` to select a native object partition count from 1 to 128.
The default is 96. The report records the count and the number of warning and
error lines in the completed cold build. After timing, the benchmark compares
those lines in order with every edited build and every baseline restoration.

The directory contains the source export, initially empty caches, linked
compiler, build logs, checked artifacts, and `results.json`. Cold timings
list each checkpointed invocation. Warm timings include five linked rebuilds
for each of the three edit types. After each series, a separate rebuild, excluded
from the edit timings, restores the baseline compiler. Its driver object must match the cold
build byte for byte, and its linked executable must reproduce the baseline
EDIR fixture. Earlier runs through Stage1 revision `247101f3e` restored only
the source between series, so the first build in the next series also reverted
the previous edit. A deadline or a fixture mismatch stops the
run. Use the same Python and LLVM toolchain for comparisons.

## Build configuration

Compile `src/driver/elisac.elisa` with Stage0 at `-emit obj -O0`. Build the
LLVM bridge concurrently with `scripts/build_stage1_llvm_bridge.sh`, then link the
object, bridge and weak profiler hooks using the Darwin flags in
`scripts/elisac_stage1_seed.sh`. Set `ELISACORE_TRUSTED_RUNTIME_SOURCE` to the
checkout’s absolute `elisacore_std/elisacore_runtime_concurrency.elisa` path.
Use 96 object partitions, parallel IR and parallel optimization, GOGC 300,
persisted SMT proofs (including declined verdicts), and an empty retained-server
setting. Keep the absolute spellings of all directories fixed across runs.

For the cold baseline, start with empty build, bridge and SMT caches and a new
XDG cache home. The linked product took 82.31 seconds cumulatively across four
checkpointed invocations. For the edit rows, reuse those caches and use five
different edits in each series so that earlier whole-object results cannot be replayed.

## Runtime checks

- Compile a fixture containing `def main() -> i64: return 42` with `-emit edir` and
  `ELISA_EDIR_SOURCE_ROOT` set to the fixture directory. Keep its baseline artifact.
  In the core-IR artifact emitter, replace the emitted constant operand
  `program.left` with five distinct integers. Each rebuilt compiler must
  change exactly the expected little-endian instruction operand.
- Change the diagnostic produced for an incompatible writable numeric record
  field in `src/driver/pymodule/value_conversion/struct_py_to_c.elisa`. Build the writable-record
  fixture with each compiler, pass an empty list as its counter field and check
  that its Python TypeError contains that revision’s unique diagnostic.
- Change `ElisaEDIR::Schema::PROGRAM_VERSION` to five distinct integers.
  The header writer in a different file consumes this declaration. Check that
  precisely bytes 4 through 7 of the EDIR artifact encode the new version.

A separate body edit instrumented with build timing and analysis-cache diagnostics
restored 466,507,790 bytes of semantic state in 900 ms and updated one body in
240 ms. Partitioned IR and object preparation took 1.917 seconds and merging took
64 ms. Only one native partition was emitted (80 ms). Reducing full-module IR
preparation and baseline restoration is the next opportunity for warm builds.

## Stage0 specialization change

Stage0 revision `58da1c12` shares immutable aligned-call arguments between
parallel specialization workers. The comparison used Stage1 revision
`6eb293ab5`, two Stage0 binaries built with the same Go toolchain and
`-buildvcs=false`, and separate caches populated from empty directories.
All edit builds used the warm-cache O0 configuration above. The order of the
control and candidate alternated for the five EDIR body edits.

| Stage0 and edit | Five linked build times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| Control `ffb9ba36`, EDIR body | 3.969, 3.932, 3.919, 4.237, 3.882 | 3.932 | 4.237 |
| Candidate, same EDIR body edits | 3.639, 3.413, 3.653, 3.452, 3.654 | 3.639 | 3.654 |
| Candidate, Python writable-buffer diagnostic | 3.342, 3.423, 3.362, 3.407, 3.460 | 3.407 | 3.460 |
| Candidate, shared EDIR version | 3.737, 3.601, 3.564, 3.619, 3.591 | 3.601 | 3.737 |

Each edit completed in one invocation and passed its runtime check above.
The matched body edits produced identical diagnostic streams for both compilers.
A separate candidate body edit spent 903 ms restoring 466,890,079 bytes of
semantic state and 1.451 s preparing IR and partitions. It emitted one native
partition in 78 ms and merged objects in 62 ms.

Starting from empty caches, the control took 82.892 s across four invocations
and the candidate took 89.403 s across four. Each of the first three
invocations saved an analysis checkpoint. Neither build met the 30 s
single-invocation goal. The candidate met the 5 s shared-edit target and
both local-edit medians remained above 2 s.

### On-demand specialization graph rows

Stage0 `4adae921` reads frozen call edges and strongly connected component
rows on demand. Five different EDIR body edits were applied separately to each
bootstrap compiler in alternating order, using the same warm O0 configuration.

| Stage0 | Five linked build times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| Parent `58da1c12` | 3.668, 3.605, 3.584, 3.817, 3.689 | 3.668 | 3.817 |
| On-demand rows | 3.603, 3.323, 3.678, 3.512, 3.794 | 3.603 | 3.794 |

Three pairs were faster and two were slower. Every fixture observed the edited
operand, each pair produced identical diagnostic logs, and the final driver
objects matched byte for byte. The candidate's empty-cache build took 88.175 s
across four invocations (23.302, 21.050, 20.205 and 23.618 s). Its linked
compiler built the library from a clean source export, passed all 13 library
tests, and ran the two-layer experiment.

### Cold solver profile

Starting with empty caches, the same Stage0 candidate compiled the O0 driver
under the 30 s supervisor with `ELISA_SMT_RLIMIT_LOG` enabled. This observer
requires fresh semantic analysis. The deadline terminated the build during
analysis. Grouping the completed log rows by function and summing the solver's
elapsed microseconds identified the following proof workloads.

| Function | Completed checks | Accumulated solver seconds |
| --- | ---: | ---: |
| `scan_instruction` | 514 | 18.864 |
| `easm_compose_span` | 249 | 11.767 |
| `next_top_level_separator` | 80 | 2.458 |
| `paths_overlap` | 68 | 1.922 |

Workers can check obligations concurrently, so these totals overlap in wall
time. The trace ends at the deadline and excludes unfinished checks. The EASM
operand scanner and span composer are candidates for reducing proof cost while
retaining their contracts and positive and negative proof fixtures.

### Function value usage scan

Stage0 `08ee18dc` skips scalar fields while looking for identifiers used as
values. Across five runs of `BenchmarkRetainedFuncNameUsageUpdate/full_scan`
(4,096 declarations), the median fell from 2.081 ms to 1.360 ms. The parent
and candidate cold builds emitted the same 35,099 diagnostic lines after
normalizing their different source-export paths.

The checked benchmark above used this Stage0 and Stage1 revision `1c3c6bd2d`.
The empty-cache build took 82.448 s across four invocations. The three edit
series each reused those caches and passed all five runtime checks.

| Edit | Five linked build times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR body | 3.368, 3.273, 3.321, 3.555, 3.583 | 3.368 | 3.583 |
| Python binding diagnostic | 3.463, 3.459, 3.685, 3.463, 3.516 | 3.463 | 3.685 |
| Shared EDIR version | 3.699, 3.735, 3.779, 3.661, 3.693 | 3.699 | 3.779 |

### Restoring object descriptors

Stage0 `e729e733` uses eight bytes per object descriptor and stores alias
dimensions with the alias record. Five paired fresh-process restores of the
same 443 MiB Stage1 semantic snapshot compared this change with its parent
`74e43244` at GOGC=300. Median restore time was 801 ms, down from 830 ms.
Median allocations during restoration fell from 2,103 MiB to 2,065 MiB.

The linked O0 benchmark used Stage1 `3b56c5d48`. Starting with empty caches,
four bounded invocations took 21.902, 21.230, 19.728 and 21.672 s, totaling
84.532 s. The warm edits reused those caches.

| Edit | Five linked build times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR body | 3.393, 3.215, 3.198, 3.368, 3.405 | 3.368 | 3.405 |
| Python binding diagnostic | 3.239, 3.265, 3.243, 3.413, 3.301 | 3.265 | 3.413 |
| Shared EDIR version | 3.528, 3.534, 3.453, 3.474, 3.526 | 3.526 | 3.534 |

All 15 edited executables passed their behavior checks. Each completed build
produced the same 35,099 diagnostics as its corresponding run in the preceding
table after normalizing the source paths. The linked body-edit median matched
that earlier run to three decimal places. The rebuilt compiler also passed
all 18 library tests with NumPy, and the two-layer example ran and type-checked.

### Store-scan cache during shared specialization

A synchronized Go heap profile of an O0 EDIR operand edit attributed 122.9 MiB
of allocations to copying the store-scan taint map during partition lowering.
Stage0 `056ae8ea` reads settled rows from the frozen analyzer and saves new
rows in the private worker. On the same edit, the candidate profile contained
no sampled allocation at that clone site. Other map clones in partition
lowering still accounted for about 1.54 GiB.

Five distinct checked edits of each kind used Stage1 `247101f3e` and the
warm-cache linked benchmark above.

| Edit | Five linked build times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR body | 3.306, 3.219, 3.164, 3.294, 3.205 | 3.219 | 3.306 |
| Python binding diagnostic | 3.300, 3.315, 3.328, 3.217, 3.316 | 3.315 | 3.328 |
| Shared EDIR version | 3.421, 3.406, 3.418, 3.469, 3.519 | 3.421 | 3.519 |

All 15 edited compilers passed their behavior checks. All 35,099 diagnostics
matched the earlier build for each edit after normalizing source paths.
Starting with empty caches, the four bounded invocations took 21.095, 21.209,
16.848 and 21.221 s (80.373 s total). These wall times come from separate
benchmark runs and include run-to-run variation.

### Isolated edit series

With baseline rebuilds between series, Stage0 `056ae8ea` compiled Stage1
`9052f1115` at O0 from empty caches in 80.060 s across four invocations.
All three baseline rebuilds reproduced the cold driver object and EDIR fixture.
The restored product passed the 20 library tests from a clean source export.

| Edit | Five warm linked build times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR body | 3.355, 3.246, 3.188, 3.282, 3.301 | 3.282 | 3.355 |
| Python binding diagnostic | 3.282, 3.283, 3.340, 3.287, 3.359 | 3.287 | 3.359 |
| Shared EDIR version | 3.513, 3.434, 3.562, 3.554, 3.606 | 3.554 | 3.606 |

In a separate build with `ELISACORE_BUILD_TIMING=1`, changing
`PROGRAM_VERSION` from 8 to 700 changed exactly the four version bytes in
the EDIR header. The partition schedule placed the dependent
`ElisaEDIR.append_header` in partition 23. Only that partition emitted native
code (84 ms). Partition 0, containing the unrelated `Backend.cabi_hfa_count`,
reused its native code. IR and partition preparation took 1.355 s and the
object merge took 54 ms.

### Cold operand scanner branch experiment

Stage0 `056ae8ea` compiled a small O0 object that includes
`src/backend/easm/easm_text_scan.elisa` and `src/backend/easm/easm_operand_scan.elisa`
and returns the operand count for `movq (%rax), %rbx`. Each invocation used a
fresh SMT cache, disabled the build cache and retained server, and wrote
physical solver-check timings with `ELISA_SMT_RLIMIT_LOG`. The source path
stayed fixed. The order was original, combined, combined, original.

| Closing-parenthesis rejection | Object build wall seconds | Physical checks attributed to scanner | Aggregate solver seconds |
| --- | --- | ---: | --- |
| Separate early returns | 12.223, 12.463 | 532 each | 13.516, 13.615 |
| Combined with short-circuit `or` | 11.767, 12.090 | 500 each | 12.591, 13.075 |

All four object builds succeeded with the same padding warning. The combined
condition rejected a closing offset before the opening offset or at the
end of the operands. Neither branch changed the public contract. The
source-binding gate checks the two original returns individually. The
experiment stayed in a private source copy.

The baseline trace attributed 238 checks to initial quantifier weakening
(4.32 aggregate seconds) and 14 to its full-budget retry (1.16 aggregate
seconds). Solver checks can overlap. These figures isolate one scanner and
do not establish a linked Stage1 speedup.

### Speculative solver queries during cold compilation

Using the same unmodified scanner fixture and fresh caches, compare Stage0
`056ae8ea` with a private build that sets `maxPrefetchHelpers` to zero.
This switch makes the worker finish the cheaper proof attempt before starting
the full query. The solver budgets and required proofs are identical.

| Solver configuration | Object build seconds | Physical checks across the fixture | Aggregate solver seconds |
| --- | --- | --- | --- |
| Prefetch enabled (first and fourth runs) | 12.205, 11.968 | 955, 956 | 17.177, 16.698 |
| Prefetch disabled (middle two runs) | 13.953, 13.652 | 708, 708 | 12.208, 12.415 |

All four builds produced byte-identical objects and diagnostics. Disabling
prefetch saved solver work but increased median wall time by 1.72 s. The
additional queries overlap on the tested host.

The private build also linked Stage1 `872e5c16d` at O0 from empty caches
in 82.613 s across four invocations (21.764, 20.853, 18.298 and 21.698 s).
The earlier prefetch-enabled run took 80.060 s. These full-build measurements
were taken separately, with other inspection work on the host, so the
2.553 s difference cannot be attributed solely to prefetch.

| Warm edit | Median of five linked builds (seconds) | Slowest (seconds) |
| --- | ---: | ---: |
| EDIR body | 3.443 | 3.568 |
| Python binding diagnostic | 3.550 | 3.689 |
| Shared EDIR version | 3.699 | 3.934 |

All 15 edited compilers passed their behavior checks. Each emitted the
same 35,099 diagnostics as its baseline after source-path normalization.
The scanner result favors keeping prefetch enabled. For warm edits the
partition-lowering profile points to a different cost. Cloning the
`fillMayAdoptSet` call-graph summary alone allocated 103.86 MiB across
specializations of the measured EDIR body edit.

### Frozen fill-adoption facts

Stage0 `41f6b6bd` lets specialization workers consult the frozen call-graph
summary when their private declaration map has no entry. Private entries
take precedence, including explicit false values. An unknown declaration
retains the conservative result. A heap profile of an EDIR body edit found
no sampled allocation at the summary clone site (previously 103.86 MiB).
The instrumented build spent 1.727 s preparing IR and partitions, including
103 ms emitting one native partition, followed by 67 ms merging objects.

| O0 edit of Stage1 `efef0a72e` | Five warm linked builds (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR body | 3.499, 3.409, 3.366, 3.353, 3.435 | 3.409 | 3.499 |
| Python binding diagnostic | 3.448, 3.364, 3.390, 3.419, 3.371 | 3.390 | 3.448 |
| Shared EDIR version | 3.583, 3.547, 3.593, 3.600, 3.890 | 3.593 | 3.890 |

Starting from empty caches took 89.075 s across four invocations
(27.085, 20.860, 18.848 and 22.282 s). The first invocation overlapped
with the end of an earlier experiment. The cold build and each edited
compiler reproduced the 35,099 baseline diagnostics. All 15 behavior
fixtures passed. The restored compiler passed all 20 tests of library
`abc1692` from a clean export, and the two-layer example ran and type-checked.

A second comparison alternated parent and candidate order across five new
body edits, using each compiler's own warm cache and checking the emitted
operand after every link. The parent median was 3.738 s (maximum 4.136 s).
The candidate median was 3.748 s (maximum 4.063 s). The allocation saving
did not produce a measurable linked-build speedup in this comparison.

### Worker count on warm body edits

On the 10-core M5, Stage0 `41f6b6bd` built and linked Stage1 `efef0a72e`
at O0 for five distinct EDIR body edits per setting. All runs shared the
warm caches and used 96 partitions, GOGC 300 and build timing enabled.
The settings were interleaved. Each emitted operand matched its edit, and
each build reproduced all 35,099 diagnostics.

| GOMAXPROCS | Median linked seconds | Slowest seconds |
| --- | ---: | ---: |
| Host default | 3.530 | 3.565 |
| 8 | 3.582 | 3.678 |
| 6 | 3.706 | 3.939 |
| 4 | 4.295 | 4.400 |

A separate CPU-profiled edit emitted native code for one partition in 101 ms.
Partition preparation took 1.934 s wall time. Lookup compares exact current
LLVM bitcode after lowering. The saved schedule supplies membership for work
ordering but cannot certify that a changed declaration or semantic fact leaves
the generated bitcode unchanged. The profile attributed 3.58 CPU seconds
to function-body lowering and 0.93 CPU seconds to serializing partition bitcode.
These CPU samples include parallel workers and do not add up to wall time.

### Partition count on the O0 edit workload

Stage0 `41f6b6bd` linked five distinct warm body edits per layout on the
10-core M5. Each layout received one priming edit before timing. Subsequent
edits interleaved layouts and used unique literal values. Every linked
compiler emitted its expected operand. Every timed build emitted native
code for one partition.

| Partitions | Median linked seconds | Slowest seconds | Median IR and partition seconds | Median native ms |
| ---: | ---: | ---: | ---: | ---: |
| 32 | 3.539 | 3.607 | 1.713 | 336 |
| 64 | 3.428 | 3.462 | 1.598 | 149 |
| 96 | 3.559 | 3.634 | 1.628 | 88 |

A separate full run used `--partitions 64` on Stage1 `095672e1a`. The
empty-cache build took 80.593 s across four invocations (20.643, 21.044,
17.524 and 21.382 s). The linked compilers from five warm edits of each
kind gave these results.

| Edit | Median seconds | Slowest seconds |
| --- | ---: | ---: |
| EDIR body | 3.351 | 3.489 |
| Python binding diagnostic | 3.499 | 3.568 |
| Shared EDIR version | 3.641 | 3.699 |

All edited products passed their behavior fixtures. The completed cold build,
all edited builds and all baseline restorations emitted identical sequences
of 35,099 diagnostic lines. The restored compiler passed all 21 tests from
a clean export of library `cd132a1`. Its two-layer example ran and type-checked.
The 64-partition advantage was small and workload-specific. The benchmark
continues to default to 96 for comparison with earlier runs.

### Ten-second rebuild deadline

The benchmark applies a 10-second process-group deadline to each Stage1 build,
including the link, and records that limit in successful reports. With warm
96-partition caches, Stage0 `41f6b6bd` built a new EDIR body edit in 4.013 s.
The linked compiler emitted the edited operand 9102711.

A separate fresh-cache run used a private Stage0 with an experimental
checkpoint integer encoder and captured the first six seconds of its CPU
profile. At 2.425 s into Stage0, the bootstrap scheduler allocated 16.542 s
to its analysis step. The outer supervisor killed the process group at its
10-second deadline (10.024 s including supervision). The invocation exited
124 before publishing a checkpoint or a linked compiler. The CPU profile
covers the Go process and excludes external solver CPU time.

With the 10-second supervisor, Stage0 `41f6b6bd` compiled and linked
Stage1 `efef0a72e` at O0 using its warm 96-partition caches. The five edits
per series used the distinct markers 50271, 50372, 50473, 50574 and 50675.

| Edit | Median linked seconds | Slowest seconds |
| --- | ---: | ---: |
| EDIR body | 3.549 | 3.778 |
| Python binding diagnostic | 3.483 | 3.562 |
| Shared EDIR version | 3.717 | 3.818 |

Each linked product passed its behavior fixture. Each baseline restoration
reproduced the original driver object and EDIR fixture. All 18 builds
reproduced the cold baseline's 35,099 diagnostic lines. Using the last
restored product, a clean export of library `cd132a1` passed all 21 tests,
including the independent trajectory comparison. Its two-layer example ran
and type-checked. Fresh-cache completion remains open.

### Input preparation for cold scanner proofs

Stage0 `41f6b6bd` compiled the O0 operand-scanner fixture above with an empty
proof cache. A stdin tee captured the 12 Z3 5.4.1 process streams, including
speculative checks. Replaying the 955 independent checks serially, with an
echo barrier after reset, after sending the declarations and assertions, and
after check-sat, separated preparation from solving. Preparation includes
pipe transfer, parsing, assertion processing and barrier latency.

| Offline replay | Setup bytes | Reset seconds | Preparation seconds | Check-sat seconds |
| --- | ---: | ---: | ---: | ---: |
| Original | 172,168,393 | 0.086 | 9.819 | 5.505 |
| Repeated subexpression bound with let | 105,288,864 | 0.098 | 6.458 | 5.609 |

The experiment factored one repeated parenthesized term of 64 to 8192 bytes
per eligible assertion of at least 1024 bytes. It selected the largest
estimated saving above 128 bytes and skipped assertions with quantifiers,
existing binders, annotations, strings or comments. Each pair of checks
returned the same verdict and Z3 resource count. A second replay used all
commands in the original order, including model and reason queries, on each
of the 12 streams. Responses matched after excluding timing and allocation
statistics, retaining resource counts and normalizing warning coordinates.

The replay excludes transformation time and serializes work that overlaps in
the compiler. This result identifies repeated SMT text as a cold-build cost.
The production compiler still emits the original queries. Generalizing the
experiment requires scope-safe construction and end-to-end timing with the
transformation included.

### Compact string-slice length terms

Stage0 `c9a87318` emits nested SMT-LIB let bindings for the common clamp
expression used by two string-view slice length paths. The bindings share
the base length and bound terms in their caller scope. The solver test
checks equivalence to the expanded expression even when the supplied
terms use the same names as the local bindings.

The O0 scanner fixture used empty proof caches and no build cache. In
parent, candidate, candidate, parent order, compile times were 14.365,
7.801, 7.155 and 12.335 s. All four objects and diagnostic logs matched
byte for byte. Each run recorded 37 satisfiable and 162 undecided checks.
Speculative checks varied slightly in count, with 756 to 759 unsatisfiable
checks per run.

The fresh-cache linked Stage1 attempt still exited 124 at the 10-second
deadline. The first six seconds of its Go profile included 0.28 CPU seconds
in system calls under declaration analysis. The profile excludes solver
processes. The scheduler still budgeted 16.473 s for its first analysis
step, and the invocation produced neither a checkpoint nor a linked compiler.

### Signed slice-bound sharing experiment

A private Stage0 build also used a let binding for the input to the
signed 64-bit slice-bound conversion. A solver test with arbitrary integer
inputs passed, including an input that refers to a free name matching the
local binder. The original scanner comparison protocol used a fresh proof
cache on each invocation and ran parent, candidate, candidate, parent.
The parent took 7.087 and 7.208 s. The candidate took 7.547 and 9.040 s.
The objects and diagnostic logs were byte-identical. The additional binding
was dropped after the comparison.

In the earlier faster run with only slice-length sharing enabled,
`scan_instruction` still accounted for 532 physical checks and 6.523 s
of aggregate solver exchange time. `next_top_level_separator` accounted for
77 checks and 1.614 s. These exchange times include solver input preparation
and can overlap. They point to the checks within those two functions as
the larger remaining costs on this fixture.

### Slice-length zero-case experiment

The candidate combined the empty-view and reversed-bound checks into one
condition before subtracting the clamped bounds. The symbolic equivalence
test and focused string-view semantic tests passed. In parent, candidate,
candidate, parent order, the fresh-proof-cache scanner runs took 9.022,
7.919, 7.191 and 7.127 s. All four objects and diagnostic logs matched
byte for byte. Each candidate run recorded 166 undecided solver responses,
compared with 162 in each parent run. This comparison did not establish a
repeatable speedup, and the extra undecided results favor keeping the
current encoding.

The candidate's Stage1 build from empty caches again exited 124 at the
10-second deadline, with 10.025 s elapsed including supervision. The
compiler budgeted 16.402 s for its first analysis step. The Go profile
covered the first six seconds, including 0.36 CPU seconds in function body
analysis. Solver processes are outside that profile.

### Cold analysis with a one-second step cap

Use `--bootstrap-step-seconds 1` to reproduce this checkpoint scheduling
experiment. It caps each cold analysis step. A declaration can still run
past that cap. The supervisor continues to enforce 10 seconds on each
invocation through linking.

Stage0 `c9a87318` started from empty caches. The first 28 invocations each
saved a checkpoint and exited 75, taking 118.268 s in total. The slowest
was 8.212 s. Invocation 29 checkpointed all 19,540 declarations, spending
3.143 s on the 383,891,832-byte checkpoint. It then processed 3,919
late return-borrow frames before the supervisor terminated the process
group. The partial run took 128.294 s across all invocations. The durable
checkpoint includes the completed declarations and no final-check phases.

The timed-out invocation's six-second CPU profile attributed 0.99 CPU
seconds to writing 64-bit frame-size entries and 1.44 CPU seconds to
decoding values, including callees. The step cap enables progress through
declaration analysis under the supervisor. The run did not produce a linked
compiler or establish a complete checkpointed time.

### Rebuilds after edits with the compact slice proofs

Stage0 `c9a87318` linked the Stage1 benchmark at O0 using its saved analysis
state. With warm 96-partition caches, each of the following series ran five
distinct edits through the 10-second supervisor.

| Edit | Median linked seconds | Slowest seconds |
| --- | ---: | ---: |
| EDIR body | 3.412 | 3.480 |
| Python binding diagnostic | 3.446 | 3.512 |
| Shared EDIR version | 3.657 | 3.729 |

All 15 linked compilers passed their behavior fixtures. They and the three
baseline restorations reproduced all 35,099 baseline diagnostic lines.
The restored driver objects and EDIR fixtures matched the originals.
A separate warm Stage0 rebuild after a Go function-body edit took 1.83 s
including linking. The rebuilt executable printed the edited help text.

A clean source export of library `dd74f66` built with the restored Stage1
compiler and ran the two-layer example on Python 3.14. Pyright reported
zero errors for the example and native interface test. The independent
trajectory reference passed. A second build with a NumPy-enabled Python
ran all 22 tests, including the optional NumPy matrix check.

The 10-second acceptance limit applies to rebuilds after edits. The
checkpointed fresh-cache experiment is a separate measurement. Its
saved declaration checkpoint was resumed with one step per invocation
(`ELISACORE_ANALYSIS_BOOTSTRAP=1` with a one-second analysis cap). A
later invocation completed analysis and published the state before the
supervisor stopped it. The next invocation linked in 4.274 s from that
state. Nominal invocation wall times totaled 197.963 s across 40
invocations, including the two timeouts and the final link.
