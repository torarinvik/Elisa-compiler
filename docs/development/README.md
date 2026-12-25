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

The full suite and the fast check leave part of their longest work to the
nightly suite: the gen3 self-hosting fixpoint, three quarters of the
differential corpus, the -O3 builds of three quarters of the
optimisation-pipeline fixtures, and the pipeline fixtures that include the
compiler's own sources (each compiles half the compiler). The corpus and the
-O3 builds cover a different quarter each day, so four days of full runs reach
every program. Run the nightly suite about every other day, in the
background:

```sh
test/parity/run_all.sh --profile nightly
```
Some tests also need host tools such as Z3, Node.js, or CPython development
headers. The [CI workflow](../../.github/workflows/parity.yml) documents the
toolchain used for the hosted lexer and code generation checks.

### While you iterate: the fast check

The full suite takes hours, and most of it does not concern any one change.
While you work on a fix, run the fast check instead:

```sh
test/parity/fast_check.sh
```

It answers one question quickly: is the compiler still right where this change
reaches? It works in four steps:

1. **Rebuild.** If `bin/elisac-stage1` is older than the sources, it rebuilds it
   with `scripts/elisac_stage1.sh --rebuild`. That rebuild compiles the compiler
   with this checkout's previous Stage1 product. Each of its object emission
   processes optimises its own functions, so the rebuilt compiler runs slightly
   slower than a seeded one (`ELISA_STAGE1_PARTITION_OPTIMIZE=0` optimises the
   whole module instead). Those processes keep their objects in
   `build/stage1-part-cache` and reuse the ones an edit did not change
   ([partition object cache](../compiler/partition_object_cache.md)). A seed
   from Stage0 takes much longer. A checkout needs one seed before its first
   rebuild. A `--rebuild` returns at once when the product is already current
   and was itself built this way; `ELISA_STAGE1_REBUILD_FORCE=1` rebuilds anyway.
   A new worktree with no product adopts another worktree's product when that
   product is current for the new worktree's sources, so it needs no seed, and
   keeps a snapshot of it to rebuild with after the first edit; when it is not,
   the rebuild compiles the new worktree with that product instead. The rebuild spends its first half on one core, so the chosen checks
   that never run the Stage1 product (they use only Stage0 or read the sources)
   run alongside it, at a lower priority (on macOS also under the utility QoS
   clamp, which keeps them off the performance cores the rebuild wants), so they
   use the cores the rebuild leaves idle instead of slowing it down. Such a check says so on a line of its
   own, `# gate-product: none`, and `fast_check_smoke.sh` fails if the check or a
   helper it calls names the product.
2. **Choose checks.** It looks at the files you changed since the last commit
   (untracked files included). [`fast_check_areas.tsv`](../../test/parity/shared/gate_runner/fast_check_areas.tsv)
   maps each source folder to the checks that cover it; a formatter change, for
   example, runs the `fmt` parity checks. A changed test file runs the smokes
   beside it and the smokes that name it or its folder. A small core set always
   runs: lexer, parser and semantic acceptance parity, the token and AST oracles,
   and the product smoke.
3. **Run.** It runs those checks through `run_all.sh --profile 'only:…'`, on the
   same worker pool and with the same caches as the full suite. Many checks read
   their results through a reporter that the new product compiles from the
   semantic layer (`build/parse_report`). Those checks wait for it; the others
   start while it is built, on one worker fewer, since the build takes one. A check that never uses the reporter says so on a
   line of its own, `# gate-reporter: none`, and `fast_check_smoke.sh` fails if
   the check or a helper it calls names the reporter. Stage0's answers
   come from its cache, so after the first run in a checkout a check costs only
   Stage1's share. A check written in Python reads those stored answers in its
   own process (`tools/s0cache_in_process.py`) instead of starting the cache's
   command for each program. A check that compiles a large part of the compiler with
   Stage0 also gains from Stage0's own state: Stage0 keeps each program's
   analysis and optimised partitions between runs, so after an edit it re-checks
   and re-optimises only what changed. `resolve_smoke.sh` builds the semantic layer
   once for both of its probes and asks for partitioned optimisation for that reason, and `-emit test` builds its
   generated test runner the same way. A check that took over two minutes
   (`ELISA_FAST_CHECK_MAX_SECONDS`, default 120) the last time a fast check ran
   it is left to the full suite, and the run lists it first. Those times are the
   fast check's own (`build/fast-check/timings.tsv`): a check takes far longer
   in a cold full run than after an edit, when Stage0 re-checks only what
   changed, so a check the fast check never ran runs once to find out. Of each
   sweep over many programs it runs one shard, a different one on every run, so
   a few runs in a row cover the whole sweep, and it splits that shard so every
   worker takes a part. That way the fast check answers in minutes.
4. **Compare.** It compares each check with a baseline kept in
   `build/fast-check/baseline`. A check that passed there and fails now is
   reported as a **new failure**. For a check that was already failing, it
   prints the lines of the log that appeared or went away, so one more
   differing fixture still shows inside a check that was already red. The first
   time a check runs, its result becomes its baseline.

The exit status is 1 when something got worse, and 0 otherwise. Useful options:

| Option | What it does |
| --- | --- |
| `--list` | Print the checks it would run, and stop. |
| `--for PATH` | Choose checks for PATH instead of for the changed files (repeatable). |
| `--since REF` | Use the files changed since REF, for example `HEAD~3`. |
| `--also PATTERN` | Also run the checks whose name matches the glob PATTERN. |
| `--slow` | Run the chosen checks in full: also the ones over the time limit, and every shard of each sweep. |
| `--accept` | Make this run's results the new baseline, for example after committing a fix. |

A green fast check means the change broke nothing it reaches. It is not a
commit gate: run the full suite (`--profile full`) before merging, in the
background while you go on with the next fix. When you add a source folder or a
check that a folder's changes should run, add a row to the table;
`fast_check_smoke.sh` fails when a row names a check that no longer exists.

The full suite runs fastest on a many-core Linux host:
`tools/remote/remote_gate.sh --host H WORKTREE full` ships the checkout as it is
on disk and runs the suite there (see [`tools/remote`](../../tools/remote/README.md)).
It compares the result with that host's baseline the way the fast check does,
so a suite that already has failing checks still says whether this change broke
anything, and its exit status is 1 only for a new failure. The first run on a
host records the baseline; `ELISA_REMOTE_ACCEPT=1` makes a run the new baseline.
By default the host builds the compiler under test the quick way, at -O2 with
the optimisation spread over its cores; before folding into the mains, run the
suite once with `--seed release`, which builds it at -O3 as a release is built.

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

## Finding an optimisation fault

When a program runs correctly at `-O0` but not at `-O1` or above, these settings
help find the LLVM pass involved:

- `ELISA_DUMP_PREOPT_IR=<file>` writes the module exactly as it enters LLVM's
  optimisation pipeline, so it can be replayed with LLVM's `opt`.
- `ELISA_LLVM_OPTIONS="<option> ..."` passes LLVM options to the compiler, for
  example `-opt-bisect-limit=N` to run only the first N optional passes, or
  `-print-before=ipsccp` to print the module before one pass.

If `opt` does not reproduce a fault that the compiler shows with the same pipeline,
the compiler's in-memory IR holds something the text form does not, such as a
malformed constant; round-tripping the module through bitcode before optimising
shows whether that is the case.

## Linked test program cache

macOS scans each newly written program the first time it runs, which takes 50 to
200 ms, often longer than compiling and linking a small test program.
[`test/parity/shared/cached_link.sh`](../../test/parity/shared/cached_link.sh)
links through a cache in `build/linked-exe-cache`, keyed by the bytes of the
objects and the link flags, and gives the check a hard link to the cached
program. A program whose bytes did not change then runs from a file the system
has already scanned. `backend_native_smoke.sh` links its programs this way, which
cut it from about 120 s to 65 s. Programs not used for a week are removed;
`ELISA_LINK_CACHE=0` links without the cache.

## Stage0 answer cache

Most parity checks ask Stage0 and Stage1 the same question and compare the
answers. While you work on Stage1, Stage0 does not change, so its answer to an
unchanged question is always the same. [`tools/s0cache`](../../tools/s0cache)
stands in for Stage0 during the gate: it runs Stage0 once, stores the exit
status, the printed output and any `-o` file, and replays them the next time the
same question is asked. `run_all.sh` routes every Stage0 call through it; the
emit parity smokes do the same when run on their own.

A stored answer is reused only when all of these are unchanged:

- the bytes of the Stage0 binary, and of each `elisacore_std` folder Stage0 can
  read;
- the tools Stage0 reports using (LLVM, the Z3 solver and, for objects, `llc`
  and the linker);
- every argument except the `-o` path, and, when the input is given as a
  relative path, that spelling and the working directory;
- the bytes of the input and of every file it includes;
- the environment variables Stage0 reads, and the checkout the gate runs in.

Calls that link, run programs, read standard input, use include folders or
route to a retained Stage0 server are never cached. The store is
`build/cache/stage0_oracle/` in the checkout. It is limited to
`ELISA_S0_CACHE_MAX_MB` megabytes (4096 by default); when it grows past that,
the answers used least recently are removed. Set `ELISA_S0_CACHE=0` to bypass
the cache, or delete the folder to empty it. The tests in
[`stage1_build_and_bootstrap/`](../../test/parity/stage1_build_and_bootstrap/)
check that each of the inputs above turns a stored answer into a fresh Stage0
run.

A call with `-o` that Stage0 rejects is stored only when no output file existed
before or after it, and it is replayed only while the output file is still
absent. Checks that compile objects with Stage0 (the differential corpus and
driver acceptance) pass Stage0's default worker count explicitly, because
objects are cached only for an explicit `ELISACORE_CODEGEN_JOBS`.

The differential corpus also runs the programs Stage0 builds. Their exit codes
are remembered in `build/cache/stage0_runs/` by
[`stage0_run_cache.sh`](../../test/parity/shared/stage0_run_cache.sh), keyed on
the object's bytes, the runtime and link tools, the run time limit, the
working directory and the environment. A code is remembered only when Stage1's
build of the program gave the same code on the first run. When Stage1
disagrees with a remembered code, the Stage0 program is linked and run again
as before. A program that ever answers differently between two runs is marked
and always runs. Set `ELISA_STAGE0_RUN_CACHE=0` to run every program.

## Parity suite layout

[`test/parity/`](../../test/parity/) holds the parity suite: shell and Python
checks that compile programs with Stage1 and compare the result with Stage0 or
with a recorded expectation. `run_all.sh` runs every `*_smoke.sh` found below
the folder, plus the other checks it lists by path. It names each check by its
file name, so a smoke keeps its name in reports and in the recorded timings
wherever it sits. A check names the files it reads by their path from the
repository root, for example
`"$ROOT/test/parity/lexer_and_parser/parser_units/parser_smoke.elisa"`, and
keeps the programs and tables only it uses (`.elisa`, `.ll`, `.c`, `.tsv`) in
its own folder.

User code may not name the `Arena` type or write an `in OWNER:` block over a
region (see [regions](../language/memory_and_ownership/regions.md)). The
compiler's own source and many fixtures still do, so `run_all.sh` and the seed
set `ELISACORE_STD_INTERNALS=1`, which lifts the refusal in both compilers. A
smoke run by hand on such a fixture needs the same setting; a check of the
refusal itself clears it.

Every check runs as one job on a shared pool of workers; no check waits for
another. A check that sweeps many independent programs can declare
`# gate-shards: N`, a smoke or a named check alike. `run_all.sh` then runs it as
N checks named `NAME [K/N]`, so one long sweep spreads over the worker pool
instead of holding a single worker for the whole run. Shard K reads its share
from `ELISA_GATE_SHARD` through
[`gate_shard.sh`](../../test/parity/shared/gate_runner/gate_shard.sh), which
deals out the sweep's programs, the K-th of every N, so the shards together
still check every program once. On a wide pool each sweep is split further, the
declared N times the job count divided by 8, so a many-core host still has more
shards than workers; a shard left with no program passes. A sweep of only a few
programs caps that split with `# gate-shards: N, at most M`, so a wide pool runs
it as no more than M shards. Shard a check only
when its verdict holds program by program: a check that compares a total
against a baseline count needs every program in one run. The dispatcher starts
the checks in order of their last measured time, longest first, so no long
check is left to start last.

The dispatcher also keeps the checks within the host's memory. It measures the
memory each running check's processes hold, records each check's peak in
`build/gate-memory.tsv`, and starts a check only while its expected peak and
those of the running checks fit in nine tenths of the memory that was free when
the checks began (`gate_check_memory.py`). A check it has never measured is
expected to need 2 GB; the committed `gate_memory.tsv` holds measured peaks for
a fresh host, such as a rented one, and each peak is recorded as its check ends.
When the longest waiting check does not fit, the dispatcher works out when
enough running checks will have ended, by their recorded times, to make room
for it. Until then a shorter check starts only if it fits now and either ends
by that time or still leaves the longer check its memory, so short checks keep
the host busy without delaying the long ones.

Checks can still use more memory than they did before, so on Linux the
dispatcher also watches the memory the host has left. When less than 8% of it
is available and two or more checks run, it stops the check that started last
and runs it again later, expecting the memory it held when stopped; a check is
stopped at most three times. On a remote gate each compile also stops at 16 GB
(`ELISA_STAGE1_MAX_RSS_KB`), so a few runaway compiles cannot take the host.
Stage0 normally lets its heap grow far past its live data to save collection
time; the gate gives each Stage0 process a soft limit of 4 GiB (`GOMEMLIMIT`),
which halves the memory of its large compiles for a little more CPU.

A check that runs its own programs in parallel gets the gate's fair share of
the host, `ELISA_JOBS` (the host's cores divided by the pool, at least 2), and
`GOMAXPROCS` is set to the same share so Stage0's own worker pools stay within
it. A long check is made faster by splitting it into shards, not by giving it
more processes.

Many checks ask the same question of every source file of the compiler: what
does Stage1's reporter print for it? The gate answers it once.
[`source_reports.sh`](../../test/parity/shared/source_reports.sh) runs the
reporter over every file under `src/` and `elisacore_std/` and keeps the
answers in `build/source_reports.tsv`, built again whenever the reporter, a
source or the set of sources changes. A check sources the helper and counts
lines with `source_report_count` and its siblings instead of running the
reporter itself.

A check that is switched off says so on a line of its own,
`# gate-manual: REASON`. The gate leaves it out, ends its report with the list
of manual checks and their reasons, and runs them when `ELISA_GATE_MANUAL=1`. A
check must never report a failure only to say that it did not run.

The differential corpus compares what programs compute under both compilers.
Two kinds of program have their Stage0 answer recorded in
[`differential_corpus.oracle.tsv`](../../test/fixtures/differential_corpus.oracle.tsv)
instead of asked for in every gate. A program that Stage0 does not build is
recorded as `refused` and left out; one that is not recorded fails the check,
so a program that stops building is noticed. A program that includes the
compiler's own sources has its exit code recorded, because Stage0 analyses
those sources again for each such program; Stage1 alone builds it and must
return that code. After a change to Stage0 or to the programs, run
`differential_corpus.sh --audit`, which asks Stage0 about every program and
fails when a recorded answer no longer holds, and `--record` to accept what it
reports.

[`gate_qualification/`](../../test/parity/gate_qualification/README.md) holds
the faults that show the gate can fail: each is a small wrong change to the
compiler and the check that must catch it. Replay them after changing what a
check covers.

The top level keeps only `run_all.sh` and files that something outside the
folder runs or reads by a fixed path:

- `stage1_product_smoke.sh` and `fast_check.sh`, which the README and this page
  tell you to run;
- `self_host_gen3_smoke.sh`, `runtime_object_freshness_smoke.sh`,
  `backend_obj_smoke.sh`, `opt_pipeline_smoke.sh`, `memory_speed_smoke.sh`,
  `profile_hooks.c` and the programs `disjoint_opt_in_smoke.elisa`,
  `function_name_index_smoke.elisa`, `backend_flag_queries_smoke.elisa` and
  `return_type_id_index_smoke.elisa`, which the sibling repositories (the
  profiler, the proof checker and the debugger) run or compile by path;
- `backend_native_smoke.sh`, `value_threading_codegen_smoke.sh`,
  `set_real_smoke.sh`, `ir_writer_smoke.sh`, `project_report_smoke.sh`,
  `loop_value_codegen_smoke.sh`, `unsafe_permission_model_probe.py` and
  `generate_lexer_unicode_ranges.go`, which comments in the compiler's own
  sources name by path. Moving them would change those sources, and with them
  the fingerprint that tells whether the installed Stage1 is current.

Everything else lives in a folder named after the compiler area it exercises,
split into topic folders of at most 20 files. Put a new check in the topic
folder it belongs to, and split a folder by topic before it grows past 20
files. Files keep their names when they move, so
`find test/parity -name parser_smoke.sh` finds a check that an older note
names by its earlier place directly in `test/parity/`.

| Folder | What its checks cover |
| --- | --- |
| [`shared/`](../../test/parity/shared/) | Shell and Python helpers that many checks source or import: finding the compilers, building the `parse_report` and `emit_native` helpers, time limits, job counts, the compiler rebuild time guard, and `compiler_freshness_bracket.sh`, which checks both compilers fresh once before and once after a check's many compiles instead of once per compile. |
| [`shared/gate_runner/`](../../test/parity/shared/gate_runner/) | The parts of `run_all.sh` that build the artifacts every check shares (`gate_prebuild.sh`), choose checks by profile (`gate_profiles.sh`), split sweeps into shards (`run_shard.sh`, `gate_shard.sh`), dispatch checks longest first within the host's memory, holding the ones that use the reporter until it is built (`gate_dispatch.py`, `gate_check_memory.py`), reuse results through tree and compiler hashes, and record each check's measured time and memory peak (`gate_timings.tsv`, `gate_memory.tsv`), with their own checks. |
| [`lexer_and_parser/lexer/`](../../test/parity/lexer_and_parser/lexer/) | The self-hosted lexer: token parity with Stage0 (`run_parity.sh`, which CI runs), line maps, numeric suffixes and the lexer benchmark. |
| [`lexer_and_parser/parser_ast_tests/`](../../test/parity/lexer_and_parser/parser_ast_tests/) | Elisa unit tests of the syntax trees the parser builds, run by `parser_ast_smoke.sh`. |
| [`lexer_and_parser/parser_units/`](../../test/parity/lexer_and_parser/parser_units/) | Parser behaviour: recovery after errors, nesting limits, diagnostic columns, `using` order, and the parser linked behind a small C driver. |
| [`lexer_and_parser/syntax_parity/`](../../test/parity/lexer_and_parser/syntax_parity/) | Parser comparisons with Stage0 over whole corpora: accepted programs, parse-error messages, malformed input and single syntax forms. |
| [`semantic_analysis/name_resolution_and_scopes/`](../../test/parity/semantic_analysis/name_resolution_and_scopes/) | Name resolution, scopes and the type table (`resolve_smoke`, `scope_binding_smoke` and its `scope_smoke_*` parts). |
| [`semantic_analysis/declaration_checks/`](../../test/parity/semantic_analysis/declaration_checks/) | Diagnostics on declarations: duplicates, unknown types and fields, missing returns, enums and reserved names. |
| [`semantic_analysis/expression_checks/`](../../test/parity/semantic_analysis/expression_checks/) | Diagnostics on expressions: calls and their arguments, assignments, operators, casts and comparisons. |
| [`semantic_analysis/diagnostics_oracles/`](../../test/parity/semantic_analysis/diagnostics_oracles/) | Diagnostics compared with Stage0 across the fixture corpus: messages, lines and columns, accepted programs and the internal-suite ratchet. |
| [`semantic_analysis/semantic_pass_units/`](../../test/parity/semantic_analysis/semantic_pass_units/) | Single semantic passes and filters: claims, contracts, frames, error-set families, target predicates and the parallel pass pipeline. |
| [`semantic_analysis/compiler_atom_checks/`](../../test/parity/semantic_analysis/compiler_atom_checks/) | Small slices of the compiler's own sources ("atoms"), compiled to check regions, constants and contracts in them. |
| [`control_flow_and_patterns/pattern_matching/`](../../test/parity/control_flow_and_patterns/pattern_matching/) | `match`, `when` and `with`: arm rules, binders, `or` patterns, nested and named variant patterns. |
| [`control_flow_and_patterns/state_machines/`](../../test/parity/control_flow_and_patterns/state_machines/) | `machine` declarations: transitions, `from` arrows, `over` ranges, tag coverage and their code generation. |
| [`control_flow_and_patterns/loops_and_comprehensions/`](../../test/parity/control_flow_and_patterns/loops_and_comprehensions/) | Loops, ranges, folds and comprehensions, including range overflow and early exits. |
| [`control_flow_and_patterns/blocks_and_bindings/`](../../test/parity/control_flow_and_patterns/blocks_and_bindings/) | Block expressions, guards, lambdas, condition bindings and the scopes of their names. |
| [`ownership_and_borrowing/affine_and_linear/`](../../test/parity/ownership_and_borrowing/affine_and_linear/) | Affine and linear values, borrows and reborrows, exclusive access, and ownership through control flow. |
| [`ownership_and_borrowing/typestate/`](../../test/parity/ownership_and_borrowing/typestate/) | Typestate and derived (state-carrying) types: constructors, record updates and the owner a name belongs to. |
| [`ownership_and_borrowing/protocols/`](../../test/parity/ownership_and_borrowing/protocols/) | Protocols and their state graphs: declarations, parameters, transitions and state boundaries. |
| [`ownership_and_borrowing/references_and_nullability/`](../../test/parity/ownership_and_borrowing/references_and_nullability/) | References, optional and nullable values and value threading. |
| [`ownership_and_borrowing/never_leak/`](../../test/parity/ownership_and_borrowing/never_leak/) | The `-Wnever-leak` lint: its findings, and its suggested rewrites, each pasted, compiled and run. |
| [`ownership_and_borrowing/view_access/`](../../test/parity/ownership_and_borrowing/view_access/) | Views that may only read, and their refusal where a view that may write is expected; changes of what is not declared `mutable` (`-Wundeclared-change`). |
| [`ownership_and_borrowing/global_authority/`](../../test/parity/ownership_and_borrowing/global_authority/) | Mutable globals and the permissions ("authority") a function needs to read or change them. |
| [`ownership_and_borrowing/unsafe_capabilities/`](../../test/parity/ownership_and_borrowing/unsafe_capabilities/) | `unsafe` grants, casts, and the rules for calling C (`extern`) functions. |
| [`regions_and_memory/view_lifetimes/`](../../test/parity/regions_and_memory/view_lifetimes/) | String views and other views: how long they stay valid, how they are represented, and region pool release. |
| [`regions_and_memory/region_inference/`](../../test/parity/regions_and_memory/region_inference/) | Region parameters and their inference: scopes, ownership messages, capacities and allocation sites. |
| [`regions_and_memory/escapes_and_growth/`](../../test/parity/regions_and_memory/escapes_and_growth/) | Values that escape into globals, parameters or containers, and containers that grow. |
| [`regions_and_memory/automatic_memory/`](../../test/parity/regions_and_memory/automatic_memory/) | Automatic memory placement, with the profiles and benchmarks of its decisions (loop regions, parser scratch memory). |
| [`contracts_and_proofs/contracts_and_refinements/`](../../test/parity/contracts_and_proofs/contracts_and_refinements/) | Contracts (preconditions, `ensure`, invariants) and refinement types, also on C functions. |
| [`contracts_and_proofs/overflow_safe_proofs/`](../../test/parity/contracts_and_proofs/overflow_safe_proofs/) | The static prover near integer limits: it must give up rather than compute with an overflowed value. Also mutual `decreases` clauses. |
| [`effects_and_concurrency/effects/`](../../test/parity/effects_and_concurrency/effects/) | Effect declarations, effect rows, handlers and the filters that check them. |
| [`effects_and_concurrency/concurrency/`](../../test/parity/effects_and_concurrency/concurrency/) | Threads, nurseries, submitted tasks and atomics. |
| [`error_handling/errorset_parameters/`](../../test/parity/error_handling/errorset_parameters/) | Error-set parameters and wrappers: which error family a name means inside modules, static branches and nested scopes. |
| [`error_handling/errorset_wrapper_overload_ranking/`](../../test/parity/error_handling/errorset_wrapper_overload_ranking/) | Functions returning an error-set wrapper: how overloads are ranked and which one is chosen. |
| [`error_handling/errorset_wrapper_scopes/`](../../test/parity/error_handling/errorset_wrapper_scopes/) | Functions returning an error-set wrapper: which private functions, imports and scopes are visible. |
| [`error_handling/try_bare_variants/`](../../test/parity/error_handling/try_bare_variants/) | `try` with bare error variants and selective imports. |
| [`error_handling/try_overload_selection/`](../../test/parity/error_handling/try_overload_selection/) | `try` on overloaded calls: which overload and which error set are chosen. |
| [`error_handling/try_lookup_and_scopes/`](../../test/parity/error_handling/try_lookup_and_scopes/) | Name lookup for `try`: cached lookups, private imports and static functions. |
| [`error_handling/try_propagation/`](../../test/parity/error_handling/try_propagation/) | How `try` passes errors on and falls back: error families, subsets and nested expressions. |
| [`error_handling/catch_arms/`](../../test/parity/error_handling/catch_arms/) | `catch` arms: exhaustiveness, binders and composite error subsets. |
| [`error_handling/catch_and_raise_lookup/`](../../test/parity/error_handling/catch_and_raise_lookup/) | Which error a `catch` or `raise` names through aliases, imports and static branches. |
| [`error_handling/error_sets_and_unions/`](../../test/parity/error_handling/error_sets_and_unions/) | Error sets and error unions: resolution, subsets and zero-width results. |
| [`error_handling/qualified_error_calls/`](../../test/parity/error_handling/qualified_error_calls/) | Fallible calls through module names and generic functions. |
| [`error_handling/code_generation/`](../../test/parity/error_handling/code_generation/) | Generated code for error unions, `catch`, and error payloads passed to and from C. |
| [`generics/`](../../test/parity/generics/) | Generic functions, structs and protocol implementations, and the owner a generic name belongs to. |
| [`modules_and_visibility/module_namespacing/`](../../test/parity/modules_and_visibility/module_namespacing/) | Module namespaces: type and field names, aliases, and packed types across modules. |
| [`modules_and_visibility/private_members/`](../../test/parity/modules_and_visibility/private_members/) | Private functions and fields: when a call or field access may see them. |
| [`modules_and_visibility/static_branches/`](../../test/parity/modules_and_visibility/static_branches/) | `static if`, `static assert` and static error directives, and the names each branch sees. |
| [`modules_and_visibility/names_and_imports/`](../../test/parity/modules_and_visibility/names_and_imports/) | Name lookup across modules: qualified names, imports, constants and enums. |
| [`backend_and_llvm/native_backend_cases/`](../../test/parity/backend_and_llvm/native_backend_cases/) | The parts of `backend_native_smoke.sh` (behaviour, declines, differential, IR, and `backend_smoke_pool.sh`, which runs its cases several at a time with the same counts and log order) and other native code generation checks. |
| [`backend_and_llvm/declines_and_verification/`](../../test/parity/backend_and_llvm/declines_and_verification/) | When the backend declines a program, and checks that its output passes LLVM's verifier and links natively. |
| [`backend_and_llvm/table_unroll_pass/`](../../test/parity/backend_and_llvm/table_unroll_pass/) | Stage1's table-unroll LLVM pass and its probes. |
| [`backend_and_llvm/llvm_pass_probes/`](../../test/parity/backend_and_llvm/llvm_pass_probes/) | Other Stage1 LLVM passes: split halves, remainder reduction, zero forwarding and constant global ranges. |
| [`backend_and_llvm/llvm_pass_qualification/`](../../test/parity/backend_and_llvm/llvm_pass_qualification/) | The optimisation pipeline on chosen programs: copy elision, bounds checks, floating point and hashing. |
| [`backend_and_llvm/values_and_layout/`](../../test/parity/backend_and_llvm/values_and_layout/) | How values are laid out and copied: arrays, tuples, floats, bounds checks and enum payloads. |
| [`backend_and_llvm/payload_sizes/`](../../test/parity/backend_and_llvm/payload_sizes/) | The size of an enum whose payload is a struct, a table or another enum, wherever it is stored. |
| [`backend_and_llvm/arithmetic/`](../../test/parity/backend_and_llvm/arithmetic/) | Arithmetic and comparison of numbers: overflow, integers of different types, half precision and operands behind references. |
| [`backend_and_llvm/cross_targets/`](../../test/parity/backend_and_llvm/cross_targets/) | The objects for one target, which are the same on every system that the compiler runs on. |
| [`backend_and_llvm/export_abi/`](../../test/parity/backend_and_llvm/export_abi/) | Exported functions and the C headers the compiler writes for them. |
| [`backend_and_llvm/extern_abi/`](../../test/parity/backend_and_llvm/extern_abi/) | Calls to C functions: views, enums, optional values and opaque fields. |
| [`backend_and_llvm/packed_stores/`](../../test/parity/backend_and_llvm/packed_stores/) | Packed stores (dense, sparse and mixed profiles) and their bounds. |
| [`backend_and_llvm/stage0_backend_recorder/`](../../test/parity/backend_and_llvm/stage0_backend_recorder/) | A tool, not run by `run_all.sh`, that replays Stage0's backend tests through Stage1; see its README. |
| [`webassembly_and_gpu/webassembly/`](../../test/parity/webassembly_and_gpu/webassembly/) | WebAssembly output: 32-bit layout, components, and parity with the Python packager. |
| [`webassembly_and_gpu/webassembly_packager_tests/`](../../test/parity/webassembly_and_gpu/webassembly_packager_tests/) | Unit tests of the Python WebAssembly packager; `wasm_build_unit.py` runs them all. |
| [`webassembly_and_gpu/gpu_kernels/`](../../test/parity/webassembly_and_gpu/gpu_kernels/) | GPU kernels for NVIDIA (PTX), AMD (HSACO) and Apple Metal (MSL). |
| [`python_modules/building_and_installing/`](../../test/parity/python_modules/building_and_installing/) | Building and installing Python extension modules (`-emit pymodule`), their type stubs (`.pyi`) and manifests. |
| [`python_modules/scalars_and_text/`](../../test/parity/python_modules/scalars_and_text/) | Numbers, strings and constants passed to and from Python. |
| [`python_modules/lists_and_sets/`](../../test/parity/python_modules/lists_and_sets/) | Lists, fixed-size arrays and sets passed to and from Python. |
| [`python_modules/dictionaries/`](../../test/parity/python_modules/dictionaries/) | Dictionaries passed to and from Python. |
| [`python_modules/structs/`](../../test/parity/python_modules/structs/) | Structs passed to and from Python, including nested and recursive ones. |
| [`python_modules/views_and_buffers/`](../../test/parity/python_modules/views_and_buffers/) | Views, and Python buffers such as `bytes`, `bytearray` and `memoryview`. |
| [`python_modules/defaults_and_optionals/`](../../test/parity/python_modules/defaults_and_optionals/) | Default arguments and optional or nullable values in Python modules. |
| [`python_modules/errors/`](../../test/parity/python_modules/errors/) | Errors raised into Python and their payloads. |
| [`python_modules/enum_defaults/`](../../test/parity/python_modules/enum_defaults/) | Enums in Python modules and enum default values. |
| [`python_modules/name_lookup/`](../../test/parity/python_modules/name_lookup/) | Which declaration a name in a Python module refers to through aliases and imports. |
| [`elisa_assembly/verification/`](../../test/parity/elisa_assembly/verification/) | Elisa assembly (EASM) checks of lockstep execution, frames, registers and provenance. |
| [`elisa_assembly/toolchain/`](../../test/parity/elisa_assembly/toolchain/) | EASM templates, the assembler, the project driver, the linter and interaction with LLVM. |
| [`runtime_library/collections/`](../../test/parity/runtime_library/collections/) | Standard-library collections (dictionaries, deques, index maps, inline vectors, JSON) on the real runtime. |
| [`runtime_library/runtime_object_and_profiler/`](../../test/parity/runtime_library/runtime_object_and_profiler/) | The runtime object (linking, entry point, handles) and the profiler runtime. |
| [`runtime_library/memory_safety_checks/`](../../test/parity/runtime_library/memory_safety_checks/) | Runtime safety checks: arena and buffer overflow, string allocation and string view bounds. |
| [`stage1_build_and_bootstrap/`](../../test/parity/stage1_build_and_bootstrap/) | Building Stage1: seeds, provenance and freshness checks, the Stage0 output cache (`s0cache`) and compile time. |
| [`incremental_compilation/control_scripts/`](../../test/parity/incremental_compilation/control_scripts/) | Incremental compilation checks, including `incremental_controls_smoke.sh`, which builds the name-uniqueness, prior-key, codec and global-reuse controls as one program, and the control scripts that `incremental_prior_key_index_gate.sh` runs. |
| [`incremental_compilation/control_programs/`](../../test/parity/incremental_compilation/control_programs/) | The Elisa control programs those checks compile, and two checks of call targets and query refresh. |
| [`driver_and_tooling/emit_parity/`](../../test/parity/driver_and_tooling/emit_parity/) | `-emit` reports: the text reports checked against reviewed expected outputs in [`test/fixtures/emit_reports/`](../../test/fixtures/emit_reports/README.md), and the token, dependency, test-runner and other reports compared with Stage0 on targeted programs. |
| [`driver_and_tooling/intermediate_formats_and_projects/`](../../test/parity/driver_and_tooling/intermediate_formats_and_projects/) | The EDIR form, the IR reader and writer, project builds and the `init` scaffold. |
| [`driver_and_tooling/whole_program_oracles/`](../../test/parity/driver_and_tooling/whole_program_oracles/) | Whole programs compared with Stage0: driver acceptance, the differential corpus, adversarial programs and includes. |
| [`gate_qualification/`](../../test/parity/gate_qualification/) | Not a check: the faults that each check must catch, and the tool that replays them; see its README. |
| [`fixtures/`](../../test/parity/fixtures/) | Programs that a family of checks reads by name, one subfolder per family (view lifetimes, string views, runtime safety, packed stores, proof arithmetic, mutual decreases, GPU, Metal, C exports, protocol states); the files at its top each serve one check. |

## Runtime synchronization

The canonical standard library lives in Elisa-core. Check the vendored copy
under [`elisacore_std/`](../../elisacore_std/) against it:

```sh
scripts/check_runtime_drift.sh
```

It fails on any difference and tells the files that are only out of date, which
it gives a command to copy, from those with changes that Elisa-core lacks.
Never copy the whole folder: that would undo the changes made here.

The vendored copy keeps Elisa-core's layout file for file, so `elisacore_std/`
is the one folder of this repository that holds more than 20 files. The drift
check compares the two trees file by file, Stage0 recognizes a standard-library
file by its folder being named `elisacore_std`, and programs everywhere include
its files as `std:NAME.elisa`. Grouping its files into subfolders therefore has
to start in Elisa-core and reach this copy through the next synchronization.

Stage0 compiles this copy too when it seeds the compiler, but only the files
that the compiler's own source includes: the runtime, the arenas, the
collections, the stores and what those include. These must keep to the language
that Stage0 knows. Every other file, the JSON library for one, may use what only
Stage1 has. List the files that a seed reads, and have Stage0 read them with the
rest of the compiler's source before a change to one of them is handed in:

```sh
bin/elisac-stage1 -emit deps src/driver/elisac.elisa | grep elisacore_std/
ELISACORE_STD_INTERNALS=1 \
ELISACORE_TRUSTED_RUNTIME_SOURCE="$PWD/elisacore_std/elisacore_runtime_concurrency.elisa" \
  "$ELISACORE_BIN" -emit check src/driver/elisac.elisa
```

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
| [`compiler_regression_tests/`](../../scripts/compiler_regression_tests/) | Stand-alone regression tests that compile real compiler helpers or wrappers (region indexes, private-member checks, scheduler selection, varargs fallback, self-host guard budgets, a compiler that stops with the script that started it, Apple target predicates, the sview guard-page link) and check their behaviour. |
| [`development_probes/`](../../scripts/development_probes/) | Development aids for iterating on single compiler pieces: slicing production functions into a probe, expanding includes, limiting optimisation in probe IR, comparing checker snapshots and semantic-phase timings, and profiling retired instructions. |
| [`host_environment/`](../../scripts/host_environment/) | Helpers that describe or check the host machine: the Python twin of platform.sh, newest-LLVM discovery, toolchain fingerprints for the parity cache (with a reader for the libraries a macOS binary loads, so the fingerprint need not run `otool` once per binary), bounded process snapshots, and the load gate and host lock that keep benchmark runs quiet. |
| [`interop_packaging/`](../../scripts/interop_packaging/) | Packaging of compiled Elisa for other ecosystems: the Stage0 WebAssembly packager with its runtime cache, toolchain lookup, export-scanner client and JavaScript/TypeScript facade, the C archive bundler, and the Python stub (.pyi) generator. |
| [`semantic_parallel_audit/`](../../scripts/semantic_parallel_audit/) | The audit and generator that decides which append-only semantic passes may run concurrently and writes the parallel pipeline, split into source scanning, syntax walking, type, alias, call and effect analysis, and generation checks; it also checks that the checks the pipeline forks into child processes give a serial run's result (see [parallel diagnostic ownership](../compiler/parallel_diagnostic_ownership.md#forked-checks)). The effect analysis of a large program runs in chunks on `ELISA_JOBS` forked processes (else one per core) and merges them in definition order; its result for the source tree is kept in `build/semantic-parallel-audit/` until a source or the audit changes, and each definition's effects are kept too, so after an edit only the definitions whose bodies changed are analysed again (unless a signature, table or the audit itself changed). |
| [`semantic_parallel_audit/tests/`](../../scripts/semantic_parallel_audit/tests/) | Unit tests and shared test fixtures for the semantic parallel-pass audit and the pipeline-source reader it uses. |
| [`stage1_build_support/`](../../scripts/stage1_build_support/) | Helpers behind the Stage1 build wrappers and their tests: seed linking, seed deadlines, the retained-analysis server, install snapshots, the rebuild (`stage1_rebuild.sh`) and its partition object cache (`stage1_part_cache.py`), the Stage0 provenance alias, file waiting, and the second-generation self-host build (`self_host_gen2.sh`). |
| [`stage1_object_cache/`](../../scripts/stage1_object_cache/) | The opt-in Stage1 object cache (safe file access, merger fingerprints, publication and restore) and its unit tests. |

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
keeps its own compiler and runtime. The installer verifies the compiler against
its receipt once; each compile then only checks that LLVM's release series is
still the one the compiler was built with.

A seed builds the compiler and its runtime object for a fixed processor, so that
two machines build the same product and either runs it: `x86-64-v2` on x86-64
Linux and `generic` on AArch64 Linux. On macOS and Windows it is still the
machine's own. `ELISACORE_TARGET_CPU` names another one, and
`ELISACORE_TARGET_CPU=native` is for a compiler that never leaves its machine.
The provenance record holds the name as `target_processor`. On x86-64 Linux, a
compiler started on a processor that lacks something it needs ends with a
sentence that says what is missing.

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

The wrapper refuses a checkout's compiler when any file of the toolchain
that seeded it changes, so updating LLVM, Clang or the system linker means
seeding again. An installed snapshot is checked only against the LLVM
release series it needs. `scripts/stage1_provenance.py check-exact` compares
either one with its whole seed toolchain.

Use the rebuild time limit in [AGENTS.md](../../AGENTS.md) when working on
either compiler stage.
