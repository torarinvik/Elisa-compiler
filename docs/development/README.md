# Working on the Elisa compiler

Follow the [quickstart](../../README.md#run-your-first-program) to prepare
Stage0, Stage1, and the host toolchain. Run commands below from the repository
root with `ELISA_CORE` and `ELISACORE_BIN` set as in the quickstart.

## Verify a change

```sh
test/parity/stage1_product_smoke.sh
test/parity/run_all.sh --profile full
```

The product smoke compiles and runs native fixtures and checks that an
installed snapshot can emit an object. The full parity suite exercises
diagnostics, code generation, and self-hosting using Stage0 as a reference.
Some tests also need host tools such as Z3, Node.js, or CPython development
headers. The [CI workflow](../../.github/workflows/parity.yml) documents the
toolchain used for the hosted lexer and code generation checks.

Keep formal fixtures under [`test/`](../../test/); the inputs the tests compile
live in [`test/fixtures/`](../../test/fixtures/README.md), grouped by the feature
they exercise. The regression programs in [`test/repro/`](../../test/repro/README.md)
are grouped into folders by the part of the language they exercise; its README
lists the folders and says where a new program belongs. Store ad hoc experiments
and generated reports under `build/`. Tracked TSV tables record the diagnostic
count of every fixture in
[`test/fixtures/diagnostics/`](../../test/fixtures/diagnostics/README.md), one
table per area folder, and the gate timings used for test scheduling. The
standalone [LLVM pass tests](../../test/llvm/) exercise individual backend rewrites.
The [proof admission checks](../../test/proofs/README.md) bind Elisa proof models to the compiler
source they describe; their README explains how to run them and how their folders are organized.

## Runtime synchronization

The canonical standard library lives in Elisa-core. Check the vendored copy
under [`elisacore_std/`](../../elisacore_std/) against it:

```sh
scripts/check_runtime_drift.sh
```

The vendored copy keeps Elisa-core's layout file for file, so `elisacore_std/`
is the one folder of this repository that holds more than 20 files. The drift
check compares the two trees file by file, Stage0 recognizes a standard-library
file by its folder being named `elisacore_std`, and programs everywhere include
its files as `std:NAME.elisa`. Grouping its files into subfolders therefore has
to start in Elisa-core and reach this copy through the next synchronization.

## Scripts layout

[`scripts/`](../../scripts/) holds the build wrappers and the host-side
helpers they use. Its top level keeps only the files people run directly and
the files other repositories read by path from a compiler checkout:

- the entry points `elisac_stage1.sh` (with its seed half
  `elisac_stage1_seed.sh`), `install_stage1.sh`, `check_runtime_drift.sh`,
  `build_drivers.sh`, `build_runtime_object.sh`, `build_stage1_llvm_bridge.sh`
  and `link_windows_stage1.sh`;
- `platform.sh`, which every script sources for host flags and paths, and
  `process_rss.sh`, which the memory (RSS) guards use to watch a compiler
  process;
- the freshness checks `assert_stage0_fresh.sh` and `assert_stage1_fresh.sh`,
  `stage1_provenance.py` with its two fingerprint modules,
  `run_with_timeout.py`, `wasm_export_scan.py`, and the profiler-hook and
  Python-module runtime fallbacks.

Everything else lives in a folder named after its job:

| Folder | Contents |
| --- | --- |
| [`assembly_verification/`](../../scripts/assembly_verification/) | Host tools that assemble, fuzz, run and prove EASM (Elisa assembly) modules against LLVM's assembler and the Stage0 reference checks, plus the driver that hands a folder of .easm files to the self-hosted compiler. |
| [`compiler_regression_tests/`](../../scripts/compiler_regression_tests/) | Stand-alone regression tests that compile real compiler helpers or wrappers (region indexes, private-member checks, scheduler selection, varargs fallback, self-host guard budgets, Apple target predicates, the sview guard-page link) and check their behaviour. |
| [`development_probes/`](../../scripts/development_probes/) | Development aids for iterating on single compiler pieces: slicing production functions into a probe, expanding includes, limiting optimisation in probe IR, comparing checker snapshots and semantic-phase timings, and profiling retired instructions. |
| [`host_environment/`](../../scripts/host_environment/) | Helpers that describe or check the host machine: the Python twin of platform.sh, newest-LLVM discovery, toolchain fingerprints for the parity cache, bounded process snapshots, and the load gate and host lock that keep benchmark runs quiet. |
| [`interop_packaging/`](../../scripts/interop_packaging/) | Packaging of compiled Elisa for other ecosystems: the Stage0 WebAssembly packager with its runtime cache, toolchain lookup, export-scanner client and JavaScript/TypeScript facade, the C archive bundler, and the Python stub (.pyi) generator. |
| [`semantic_parallel_audit/`](../../scripts/semantic_parallel_audit/) | The audit and generator that decides which append-only semantic passes may run concurrently and writes the parallel pipeline, split into source scanning, syntax walking, type, alias, call and effect analysis, and generation checks. |
| [`semantic_parallel_audit/tests/`](../../scripts/semantic_parallel_audit/tests/) | Unit tests and shared test fixtures for the semantic parallel-pass audit and the pipeline-source reader it uses. |
| [`stage1_build_support/`](../../scripts/stage1_build_support/) | Helpers behind the Stage1 build wrappers and their tests: seed linking, seed deadlines, the retained-analysis server, install snapshots, the Stage0 provenance alias, file waiting, and the second-generation self-host build (`self_host_gen2.sh`). |
| [`stage1_object_cache/`](../../scripts/stage1_object_cache/) | The opt-in Stage1 object cache (safe file access, merger fingerprints, publication and restore) and its unit tests. |
| [`stage1_shard_cache/`](../../scripts/stage1_shard_cache/) | The Stage1 preoptimization shard cache (tickets, batch publication, atomic serialization) and its unit tests. |

Files keep their names when they move, so `find scripts -name wasm_build.py`
finds a helper that an older note calls `scripts/wasm_build.py`. Run every
helper and test by its path from the repository root, for example
`python3 scripts/stage1_object_cache/test_stage1_object_cache.py`. A helper
that needs a module from another folder adds that folder to Python's import
path itself, counted from its own location.

## Build outputs

The bootstrap script writes the compiler to `bin/elisac-stage1` and the
runtime object to `build/runtime/`. Both directories contain generated
files. Removing them from a checkout requires seeding Stage1 again before
compiling there. A snapshot installed with `scripts/install_stage1.sh`
keeps its own compiler and runtime.

A seed publishes the compiler and its runtime object together, and only
after both are built. While Stage0 compiles the compiler's sources, the seed
prepares everything that needs none of Stage0's output. Stage0 keeps working
after its object is complete, so the seed links the compiler from a private
snapshot of that object as soon as it exists, and accepts the link only if
Stage0 then exits successfully and the snapshot equals the object it left;
otherwise it links again from the finished object. The new compiler builds
the runtime object next, because the runtime a compiler links must be the
one that compiler produces. A runtime whose stamp still matches the new
compiler and the runtime sources is kept. Nothing is published before both
are ready, so a seed that fails or is stopped while it builds leaves the
installed compiler and runtime usable. A seed stopped at its deadline cannot
remove its staging directories; the next seed removes them.

Use the rebuild time limit in [AGENTS.md](../../AGENTS.md) when working on
either compiler stage.
