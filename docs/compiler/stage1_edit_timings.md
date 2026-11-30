# Stage1 edit timings on Apple M5

Measurements on 2026-11-30 used Stage1 source revision `785e85ad6`, the Stage0
bootstrap, and a new process per build. All timings include the linked executable.
Each compiler build ran under the 30-second process-group deadline.

| Edit | Five wall times (seconds) | Median | Slowest |
| --- | --- | ---: | ---: |
| EDIR literal emission, function body | 3.774, 3.667, 3.698, 3.794, 3.681 | 3.698 | 3.794 |
| Python writable-buffer diagnostic, function body | 3.872, 3.774, 3.755, 3.658, 3.745 | 3.755 | 3.872 |
| EDIR program version, shared constant | 4.062, 4.110, 4.015, 4.029, 4.168 | 4.062 | 4.168 |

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
  field in `src/driver/pymodule/struct_py_to_c.elisa`. Build the writable-record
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
