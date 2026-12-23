# Historical stage1 implementation plan — preserved reference

The material below is the pre-2026-09-22 plan, preserved verbatim for its detailed implementation history, reproductions, and outstanding porting work. Its dates, gate counts, machine availability, local paths, instructions, “DONE” statuses, and claimed blockers are historical and must be revalidated before use. Its priorities and permissive compatibility choices are superseded by the active roadmap above. It is not a second active execution order.

## Elisa stage1 — Implementation Plan

Gitignored working document (`.gitignore` line 15). Written 2026-09-05 against `work` at
`9305afef` plus the uncommitted effect-identity work described in §1.4. Everything marked
**MEASURED** was read from the tree, a gate script, a baseline file, or a commit message
today; everything marked **RECALLED** comes from the memory notes and the docs and must be
re-measured before a line of code is written against it (the last two audits each found
"gaps" that had already closed and a "closed" item that was still open).

The plan is ordered by **risk to correctness first, then completeness, then presentation**.
A silent wrong answer outranks a decline, a decline outranks a missing report mode, and a
missing report mode outranks a byte-parity ratchet. That is the project's standing rule and
this document does not relax it anywhere.

---

## STATUS LEDGER (updated as items close — the checklist the goal is measured against)

| item | state | evidence |
|---|---|---|
| §2.0 commit effect work | DONE 2026-09-05 | commit on `work` |
| §2.0b packed store activation + ADT ergonomics + `-emit packed` report | DONE 2026-09-05 | 26/26 matrix, differential 67/0, adversarial 360/0/0, gen3==gen4 40/40 |
| §2.1 re-baseline gate | DONE | 346 checks; 6 fail IDENTICALLY on clean HEAD (emit_ast 1/135, global_permissions 6, semantic_acceptance 2 lines, semantic_internal 1, corpus 5 declines, opt_pipeline load-flake) — pre-existing, tracked as §3.8 |
| §2.2 stale docs | DONE 2026-09-05 | README/scope/PORTING_GAPS/backend notes rewritten; drift default confirmed; 4 scripts' dead `../stage0/.../elisac-local` default repointed |
| §2.3 memory refresh | DONE 2026-09-07 | all six notes carry a superseded/closed description pointing at the plan and the closing commits (checked in place; none duplicated) |
| §3.1.4 `M::Unknown.member()` | DONE 2026-09-05 (verify pending) | `UndefinedModuleMember`, code 203, fixtures `undefined_module_member.{neg,pos}` |
| §3.3.1 `defer function` + auto-region wrap | DONE 2026-09-05 (verify pending) | predicate shared via `src/semantic/regions/automatic_regions/auto_region_wrap.elisa`; fixtures `defer_function_auto_region.{neg,pos}` |
| §3.3.3 recursive-enum bare constructor | CLOSED by §2.0b | probed a/b/c shapes: verdict parity (wording differs: stage0 talks about `new` regions) |
| §3.1.5 nested-module calls decline | VERIFIED 2026-09-06 (gate7-12 on the box, Mac gate; emit_iface nested-module printing fixed the same day) | parser qualifies body-nested modules to `Outer::Inner`; backend hoists them; bare `Inner::f()` resolves against the enclosing owner in semantic + backend |
| §3.3.5 write-through-ref | DONE 2026-09-05 (verify pending) | `mutable_ref_return_fns` side table in `resolve.elisa`; differential `write_through_mutable_ref_local`, fixtures `write_through_readonly_ref.{neg,pos}` |
| §3.2 parameter-drop leak | **CLOSED before this plan** by `1f6db0c0` — remove from work | fixture promoted |
| §3.8 (new) the 5 pre-existing gate reds | **ALL CLOSED by measurement 2026-09-06** — corpus 0 declines (both hosts), emit_ast 136/136, global_permissions 7/7, semantic_acceptance 575/575, semantic_internal 0/3210, opt_pipeline passing in three Mac gates | gate12 (box), macgate3, ver40 |
| §3.3.2 typestate call-site check | VERIFIED 2026-09-06 (diagnostics_diff 371 byte-exact; its column span fixed to the argument, diagnostic_columns 0 diverged) | `check_aggregate_state_call.elisa`: bare-local args, stage0's per-slot rule, taints on call/assign/`is`; fixtures `aggregate_state_call.{neg,pos}` validated against stage0 |
| **BLOCKER 2026-09-05 23:55** | verification stalled | a Codex agent (ChatGPT app, wasm-sdk-compiler worktree) SIGKILLs any seed/gate matching its `ps|rg` patterns, deleted `~/zzwork/seed_zz4.sh`, and renamed the gate script `.disabled`; ~10 in-tree edits await one clean seed + gate + gen3. Owner must pause that agent (see memory: elisa-verification-harness-traps) |
| §3.8 residue re-measured 2026-09-06 | emit_ast 136/136, diagnostics_diff 367 OK, semantic_internal 0/3210, diagnostics_smoke 286/286, resolve_smoke OK | copy-repo gate `~/.cache/k9`; corpus/run_differential/adversarial/gen3/global_permissions still running |
| §3.8b corpus decline `lmut_threading_value` | **CLOSED 2026-09-06, both halves** — the fixture answers 29 under stage1 (= stage0); the bare tuple `e, k <- e.step(), k` is now REJECTED with stage0's exact text and span | the if-form `e, mark <- if hit: e, mark + 100 else: e.widen(), mark` where `widen(box: lmut Box) -> Wide`; stage0 lowers it per target to `mark <- (mark+100) if hit else do: widen(&e); mark` (call for effect, `e` keeps its own value); the tuple form `e, mark <- e.widen(), mark` and the i64-returning `c.step()` if-form both compile; stage1 declines the desugared assignment to `e` at line 110 (`DECLINE Assign target=e`). The threading-type rule in `codegen_expr_calls.elisa` (~line 364) now resolves the method's declared return type but the if-desugar path still declines |
| §3.3.7 region-block return escape | **CLOSED 2026-09-06** (return shape) — `check_region_return_escape.elisa`, both of stage0's findings byte-exact on 7/7 probe shapes; the sibling STORE shape (`out <- xs` into an outer local) stays OPEN: stage0's text names a generated `__auto_NNN` region, which stage1 cannot reproduce byte-exact | `region r:` block, `xs` pushed inside, `return xs` from a `-> darray[i64]` function: stage0 rejects (escapes via return), stage1 accepts (`/tmp/esc/v2.elisa` shape; v1 with `@r` return and v3 scalar agree) |
| Linux box full list 2026-09-06 09:38 | emit_ast 136 OK, resolve OK, diagnostics_smoke 286, diagnostics_diff 367, global_permissions 7/7 OK (§3.8 closed), adversarial 360/0/0, corpus 128 match/0 mismatch/1 decline (`lmut_threading_value`), gen3 stage B OK (gen2 built gen3); gen3 stage C aborted because gen2 was invoked without the host flags (fixed in gen2/gen3 scripts); `run_differential` 23 rows are all `stage0 exit=139` (oracle's Linux products crash) | `/root/gateB.log` |
| COMMITTED 2026-09-06 | `06105654` harness parallelism, `249caefa` chunked replays + host flags, `b6a47e0e` the compiler work (§3.1.4, §3.1.5, §3.3.1, §3.3.2, §3.3.5, §3.8 alias/region/globals, host predicates) | gen3 fixpoint on the Linux box; semantics on the Mac |
| NEW §6.7b x86_64 products misbehave | OPEN | on Linux, stage1-built `parse_report` prints `match arm "" is unreachable` for enum programs and no output at all for view programs (999999 rows), while the same source is clean on arm64 — a real x86_64 codegen/ABI divergence; the gen3 fixpoint holds, so it is deterministic. Repro: any semantic diff on the box vs the Mac |
| Phase T throughput rewrite | **EXIT CRITERION MET 2026-09-06** (gate8: 542 s wall / 3942 CPU-s, was 4022 s / 9923 CPU-s) | corpus/adversarial/diagnostics/internal/acceptance/breadth/driver_acceptance parallelised; z3 5.1 on the box; `tools/remote_run.sh` + `tools/local_run.sh` detached jobs (start/wait/tail, never a stale waiter); `tools/s0cache` oracle memo; `test/parity/shared/host_jobs.sh` quota-aware fan-out; `build_emit_native.sh` closes a 12-check shared-path race; in-repo Linux clang shim `tools/linux_shim`. Full gate on the box 4022 s -> 1501 s cold with the oracle memo; the box was then destroyed (§T.7) and scoring moved to the Mac |
| §4.1 driver-side include expansion is the DEFAULT | **DONE 2026-09-06** — wrapper flattener + Python deleted; full gate 345/345 in 23m51s (was 32 min), gen3 5m23s (was ~12), acceptance 161 s (was 700-1000); fmt parity 62 -> 77 | commit on `work` |
| **FULL MAC GATE GREEN 2026-09-06** | 345/345 checks, 0 failures, 32 min wall (uncontended, per-check cache cold after the reseed) | `~/.cache/zjobs/final.log` at `8dc832b5` — the first fully green gate of this plan; §2.1's re-baseline is satisfied by it |
| §4.5 `pymodule-so` + `pymodule-pyi` in the DRIVER | **DONE 2026-09-07** — the whole pipeline (manifest, C shim, object, symbol audit, duplicate-symbol localisation, callback fallbacks, clang link, `.pyi`, auto-built runtime object) runs in `bin/elisac-stage1`; the wrapper only hands over the toolchain paths it resolved. Python is spawned for the three facts only the TARGET interpreter can answer (`EXT_SUFFIX`, `_imp.extension_suffixes()`, `INCLUDEPY`) and to render the stub, exactly as this section scoped it | 107/107 `pymodule_*_smoke.sh`; full gate 346/346 |
| §4.5 refactor prerequisite: no file over 600 lines | DONE 2026-09-07 | `61b582de`; two irreducible exceptions named in the commit |
| §4.6 delete the wrapper | **DONE 2026-09-07** — `scripts/elisac_stage1.sh` is 187 lines and parses NOTHING: `bin/elisac-stage1` is the only front door. The two host-side jobs stay — the seed build with its stale-product refusal, and running the compiler as a WATCHED child so a runaway compile is killed with a message (the one thing a literal `exec` cannot do). The driver gained the flags the wrapper used to eat (`--python`, `--python-config`, `-fnoalias`, `-fbounds-check`, `-g`, `-ftrace`, `--wit`, `-Os`/`-Oz` refusal, unknown-flag refusal), the `-o` refusal for the listing modes, report-output truncation, its own LLVM-bin-dir default, and the two-interpreter Python mismatch guard | full gate 346/346 |
| §5.1 column spans | **CLOSED 2026-09-08 — 167 agreeing / 0 pending / 0 diverged** (`a313a619`; was 42/118, then 136/28, then 160/4). The last four: a `try` propagation reports at the `try` KEYWORD (the `__try_without_else` row carries the token Pos); an unknown permission member at the FAMILY identifier (the `__invalid_console` token scan now records `scan_token_pos`); and `namespace_used_as_value`, which stage0 emits THREE times on one line in the order call form / field form / undefined identifier — stage1 raised the call form AFTER the callee walk that produces the other two, so the first reading had no span; it is raised first now, the field form spans its `.` and the undefined-identifier row the identifier. The two `duplicate_pattern_binding` rows closed with the earlier For/MatchArm Pos work. | `diagnostic_columns_smoke.sh` (DIVERGED fails the gate) |
| §5.2 parse-error wording | IN PROGRESS 2026-09-08 — ratchet **30 -> 43** (`19bbc9bf`, `5dfd21c7`, and the `when`-atom/parameter-default batch): the bare-`layout` sentence is HEAD-DEPENDENT (an enum head names the continuation `layout(soa, ...)`, a struct head does not), and `static interface` is a removed spelling in its own right (stage1 dropped the marker, matched the bare `interface` rule and leaked the body as a second error). The remaining 75 disagreements are now CLASSIFIED: 28 need a name-bearing sentence (a parser message ARENA — an sview into a local darray dangles), 5 are stage0-generic-only recovery shapes, and the rest are static sentences needing a real rejection RULE (the largest families: the removed `expr -> T` cast 4, mismatched `with`-arm bindings 3, implicit `else` unwrap 3, machine-arm refusals 6). The `when` OVERLAP family (5) is rejected at the right token already and needs only its sentence, but that sentence quotes the arms and a line number, so it waits on the same arena). | `test/parity/lexer_and_parser/syntax_parity/parse_error_message_diff.sh`, `ELISA_PARSE_ERROR_VERBOSE=1` |
| Correctness audit 2026-09-07 (module-private state, wasm widths, views, pipeline) | **DONE, 5 commits, full gate 348/348** — `65bf3b98` private globals/generic templates/loop vars no longer alias across modules; `d57422f4` wasm32 checked i64 multiply inline (no `__multi3`), width smoke validates+executes; `2cc433d5` slices address the array PLACE (no 32 KiB copies, no dangling views), view fields addressable, `check_local_view_return_escape` (stage0 still accepts — fixture is a deliberate decline); `cc4421e9` void array literal diagnosed not trapped, `test/stress/run_stress.sh` seeded both-compiler harness in the gate; `dcd8cf91` spelling parity | memory `correctness-audit-2026-09` |
| §6.1 `-emit fmt` / `doc` ratchets | IN PROGRESS 2026-09-08 — fmt **77 -> 155 byte-identical** (of 162; 7 left: law decls x2, lambda `-> T error[E]`, machine lowering x2 (hash names are FNV-1a of the ABSOLUTE source path; the rest is desugar shape), return-level grants, affine typestate) (`4c2fd3c6`, then auto-region PLACEMENT rules measured — loop-body wraps, region blocks, set/dict literals, nested forwarding; contextual `can`, `get(...)` call, bare `new VARIANT`, `.cast[sview]`, def @c_variadic; last full gate 347/348 at `3a8c9cec`, the one red a load-timeout in emit_interpret now retried) (of 162 comparable; the 22-fixture runtime family is now identical), doc ratchet raised to its measured **109**; emit_ast 140/140 throughout. Ported arms (each read off stage0's output): call argument LABELS, dotted variant patterns, `break`/`continue`, `defer` blocks, decorator ARGUMENTS on def and extern (read at the decorator's own line), `new`/`new[owner]`, tuple values, return-position `match`/`catch`, and two auto-region RULES found by one-feature probes through stage0: a CAPITALISED callee is a constructed local and `assert NAME` forwards it (this alone was the 22-fixture family — the std's `free_region`), a generic def keeps UFCS method form (stage0's analyzer cannot resolve it in a template), `enumerate/zip/reversed` are never rewritten, a source tab is four columns, tuple patterns (all-wildcard → `_`), VarDecl-position `catch`/`match`, and inline grants inside call arguments rendered from the tokens. Remaining families: the `__auto_N` naming ceiling (§7), `[@__rg_*]` inferred region params printed by stage1, VarDecl-position `catch`, lambda return types/error sets, `<fmt-decl-todo>` law decls, the redundant `export … as NAME`. | commits `fc1fa599` … |
| §3.5 silent-wrong-answer: postfix guard after a trailing grant | **FIXED 2026-09-08** `48bac916` — `STMT can Effect if COND` ran UNCONDITIONALLY (the effect-reference walker swallowed `if COND`); found through fmt parity on the runtime's fault handler, confirmed by an icmp count on both compilers; regression `postfix_guard_after_can_grant` (differential 82/82). Statement form occurs twice in the std, nowhere in the compiler's own source. | memory `postfix-guard-after-can-dropped` |
| parser acceptance gap (found 2026-09-08 by an fmt probe) | **CLOSED** — `return for x in xs \|acc=0\| -> acc:` parses (was rejected); and the fixture exposed a backend gap closed in the same commit: an untyped accumulator with a NEGATED/all-literal integer initializer (`\|best=-1\|`) declined the function in EVERY position. Differential case `return_inline_loop_value` (84 agreed). | commit after `96787393` |
| full gate 2026-09-08 (post-fmt/backend batch) | **348/348 GREEN** in 7325 s at `282e5faf` — covers the 7 commits of this session (lambda_N + thunk source line, value-optional narrowed field read, partial-decline warning, 4 fmt batches 143->155, return-position loop value + accumulator typing). One earlier red (`emit_interpret_parity_smoke`) was a LOAD TIMEOUT, not a defect: the smoke now retries a 124 with a wider budget, the corpus harness's rule. | scratch `gate_full4.log` |
| full gate 2026-09-08 #2 | **348/348 GREEN** in 11206 s at `19bbc9bf` — adds the 21-site column-span batch, the match-arm Pos, the refreshed symbol record and the two parse-error wording rules. | scratch `gate_full5.log` |
| full gate 2026-09-08 #3 | **348/348 GREEN** in 9057 s at `25a9936a` — the four parse-error commits (ratchet 30 -> 43) and the match-arm Pos. Three green full gates this session. | scratch `gate_full6.log` |
| WasmBrowser SDK compatibility 2026-09-08 | **CLOSED** — 6 defects, all found from the SDK: (1) try-propagation resolved the callee's error family by NAME, mixing two modules' families; (2) fallible callees resolved only at top level, so any `try` to a module member declined the body; (3) a qualified `try Mod::fn(...)` never matched the emitters' Ident arms; (4) a bare sibling call took its RETURN TYPE from the first same-named function anywhere (parse-order dependent, reported at the declaration -- this was the '14 declined UiHandles bodies'); (5) a loop `invariant` declined the body, though stage0 erases it; (6) an integer const was materialised at its OWN width and handed to an i64 op, emitting `i32.const` under `i64.gt_s` (wasm-only, invisible in IR text), plus ELISA_WASM_INITIAL_PAGES/MAX_PAGES ignored. Commits `1e596051`, `614180bf`, `d7d77241`, `a111b91a`. Full gate 348/348; SDK suite 370 tests OK. | scratch `gate_final.log`, `sdk_final.log` |
| §6.6 compile-CPU ratchet | TIGHTENED 2026-09-08 `6125a446` — baseline 66.5 -> 61.0 (measured 60.7 stage1/clang, 0.91x); the smoke passes at the new figure. | `test/fixtures/compile_cpu.baseline` |
| §6.5 symbol parity (nm diff) | RE-MEASURED 2026-09-08 at matched -O0: 329 comparable of 343, MISSING 7 -> **2 files** after three fixes — `555a874d` lambdas named `lambda_N` + constructor thunks carry the SOURCE line; `1ab78954` field read through a value optional proven non-null by an early-return guard (the smart-cast decline; `unwrap_or` now exported, differential case added, 83 agreed). Remaining: `inspect` (dense NodeTable, a scoped corpus gap) and `maybe`/`add_one`/`map__i64__i64` (with-`main` units internalize every non-`main` def at -O0 — a deliberate stage1 rule, `codegen_declines.elisa` set_defined_function_linkage; stage0 exports them). Partial declines (some bodies emitted, one dropped) now WARN on stderr naming the functions, exit stays 0. EXTRA rows are the known different-lowering helpers. | scratch `be_oracle.tsv`, `symfix.log`, `smartcast.log` |
| everything else | pending | |

---

## T. Phase T — THROUGHPUT AND ITERATION SPEED (do this before anything else in Phases 1–4)

Owner direction 2026-09-06: "re-write changes to heavily parallelize and similar to get maximum
throughput and iteration speed." Everything below is MEASURED on two hosts today: the MacBook
(24 GB, 8 cores, shared with other agents that kill long builds) and a Vast box (32 cores,
251 GB, Ubuntu 24.04). The numbers are the baseline the work is scored against.

| step | today | where the time goes | target |
|---|---|---|---|
| seed (stage0 compiles the 11 MB driver) | ~90 s | single Go process + LLVM -O2 | 60 s at -O0 for iteration; keep -O2 for release |
| `differential_corpus.sh` (226 programs) | **49 min** serial -> **121 s** with `xargs -P 32` (DONE 2026-09-06, same classification: 128 match / 0 mismatch / 2 declined) | one program at a time; each stage1 compile pays a z3-backed semantic gate | < 3 min — MET |
| `semantic_internal_diff.sh` (3210 replays) | 2.5 min | serial pipe through `parse_report` | < 30 s |
| `diagnostics_diff.sh` (367 fixtures) | 1 min -> **32 s** on the 8-core Mac with per-fixture `xargs -P` (DONE 2026-09-06; 367 OK) | serial | < 15 s on 32 cores |
| `adversarial_differential_smoke.sh` (387 programs) | ~11 min -> **63 s** with a 32-process pool (DONE 2026-09-06, same classification) | python driver, serial compile+run | < 2 min — MET |
| `run_all.sh` full gate (Linux box, quota 7.68 CPU) | gate1 **4022 s** (apt z3 4.8.12) -> gate2 **1171 s** (z3 5.1 + parallel driver_acceptance) -> gate4 cold **1501 s / 9923 CPU-s** (39 FAIL) -> gate5 warm **1406 s / 9226 CPU-s** (40 FAIL) -> gate6 cold, s0cache v2 **1863 s / 6129 CPU-s** (34 FAIL) -> gate7 warm **927 s / 5529 CPU-s** (32 FAIL) -> **gate8 warm, dispatch reordered: 542 s / 3942 CPU-s (32 FAIL)** -> gate9 524 s / 3820 (32) -> gate12 after §3.8b, every check re-run (new stage1 binary, no per-check cache hits): 1112 s / 5634 CPU-s, **31 FAIL** — the corpus is green | gate6's wall regressed because the fair-share formula reached `xargs -P 1` and serialised the corpus (§T.3f); gate7 added the floor + `ELISA_HEAVY_JOBS`; gate8 put `self_host_gen3_smoke.sh` (the makespan) at t=0. Oracle cache at gate8: **6670 hits / 56 misses / 2205 bypasses**, serial total 5620 s -> 4021 s | **BOTH MET**: 542 s < 600 s wall and 3942 < 4600 CPU-s |
| the eleven-check verification list on the box (2026-09-06 09:30–09:46) | **~8 min**: emit_ast 9 s, resolve_smoke 57 s, diagnostics_smoke 1 s, diagnostics_diff 4 s, semantic_internal 11 s, semantic_acceptance 6 s, global_permissions 1 s, corpus 121 s, run_differential 2 s, adversarial 64 s, gen3 206–354 s | gen3 (three self-compiles) and resolve_smoke are the serial remainder | resolve_smoke < 20 s; gen3 is inherent |
| gen3 fixpoint | ~10 min idle; **1167 s** inside a 32-wide gate; **497 s** in gate8 (started at t=0, exempt from the gate's `nice`) | three sequential self-compiles, already built at -O0 (§T.4) | IT IS the wall floor: gate8's 542 s against a 497 s critical path is 92 % efficient. Shortening it now means a faster COMPILER, not a faster harness |

### §3.8b re-measured 2026-09-06 — it is a PAIR of divergences, not one decline
A 27-line repro (`Box`/`Wide`, `def widen(box: lmut Box) -> Wide`) separates them:
- the **manifest if-form** `e, mark <- if hit: e, mark + 100 else: e.widen(), mark` — stage0
  ACCEPTS and answers 16; stage1 DECLINES `main (assignment)`. The parser desugars the manifest
  (docs/120 §6) into one `Stmt.Assign` PER POSITION (`manifest_branch_body`), which erases the
  multi-target context the threading rule needs, so the surviving `e <- e.widen()` reaches the
  single-target store path where the rule in `codegen_expr_calls.elisa` (~line 353) is not
  consulted. The tuple path DOES consult it, which is why `emit_expression` already handles it.
- the **bare tuple form** `e, mark <- e.widen(), mark` — stage0 REJECTS it
  (`cannot assign (_0: Wide, _1: i64) to i64`); **stage1 accepts and compiles it**. A PERMISSIVE
  gap that was not previously recorded: the threading reading is legal only inside the manifest
  if, not in a plain multi-target rebind.
A fix must move BOTH, and the obvious one (apply the threading rule to any single-target assign)
moves the second the wrong way.

**CLOSED 2026-09-06.** What landed, and what it took to be right:
- `manifest_branch_body` (parser_stmt.elisa) desugars each `<-` branch of the manifest to ONE
  parallel `Assign(Array(targets), <-, Array(elements))` instead of per-position statements,
  so the branch reaches the parallel emitter that already implements the threading rule. The
  ast-parity risk measured ZERO: both compilers render the manifest as one statement
  (`emit_ast` 136/136 byte-identical before and after).
- That alone regressed the corpus from 1 decline to **44** — every program embedding the
  compiler's own parser. The parallel emitter passes each target's SLOT type as `expected`,
  and two element shapes the single-target path handled specially were not: an `lmut`
  PARAMETER receiver (slot type Ref, the "bit 16" shape — `parser.advance()` was emitted at
  the pointer type and declined `(call expression)`), and `out.push(d)` (emit_expression does
  not model the five receiver-returning darray methods; the `_ = out.push(byte)` discard path
  delegates them to the statement emitter). `codegen_stmt_assign_flow.elisa` now handles both
  in place — call for effect, store nothing — and parse_report/emit_trace compile again.
- The bare form is a new semantic check, `check_parallel_rebind_threading.elisa`, from
  stage0's ACTUAL rule, which is arity-based, not type-based: a threading call CONSUMES its
  receiver target while its element stays in the tuple. Measured, one probe per row: one
  target left -> `cannot assign (_0: T0, _1: T1) to T` at that target; two left -> `tuple
  destructuring expects N bindings, got R` at the first; none left (`e, f <- e.step(),
  f.step()`) -> accepted; element spellings: ident -> declared type, `7` -> `int`, `false` ->
  `bool`, call -> return type, `k + 1` -> its type. The desugared manifest branch is exempt by
  its GENERATED position (`Ast::pos_at_line`, column 0). Fixtures `parallel_rebind_threaded`
  and `tuple_destructure_arity` (.pos/.neg), diagnostics_smoke 290/290.
- Trap for next time: my verification loop grepped the compile output for `declined|error`,
  and a semantic rejection contains NEITHER (`path:22:8-12: cannot assign …`), so the bare
  tuple read as "compiles" for one round. Check the exit code, not the wording. The candidate with the right shape is to desugar each manifest
branch to ONE `Assign(Array(targets), <-, Array(elements))` instead of per-position statements,
so the existing parallel path (which already emits every value before any store) handles it and
the bare tuple keeps whatever verdict the semantic layer gives it. Risk to measure first: the
desugar shape is what `-emit ast` renders, and stage0 already collapses this file's `main` to
ONE statement (a separate, pre-existing rendering divergence), so the ast-parity effect of the
new shape must be measured across the corpus before the change lands.

### T.3g The gate's own verdicts were load-sensitive in FIVE more places (2026-09-06)
Every one of these reported a compiler defect that did not exist, and every one passed when
the check ran alone. Listed because the shape recurs and the fix is always the same — a
timeout, a kill, or a SIGPIPE is the ABSENCE of an answer, never a different one:
- **`pipefail` + an early-exiting consumer**: `echo "$out" | grep -q PAT` takes SIGPIPE in the
  PRODUCER, so the pipeline is 141 even when the pattern matched. 372 sites in 71 harnesses;
  `when_arm_law` failed printing the very output it had matched. Rewritten to `grep -q PAT
  <<< "$out"`, or (command producers) to a plain `grep … >/dev/null` that reads all its input.
- **`malformed_input_fuzz.py`** synthesises rc=-9 for an expired 120 s compile and `abnormal()`
  scores that exactly like a crash: `deep_left_binary_chain` read as `CRASH rc=-9`.
- **`adversarial_differential.py`** retried a timeout with a wider RUN budget but kept the
  fixed COMPILE budgets, so a slow compile expired twice and became a TIMEOUT verdict.
- **`differential_corpus.sh`** filed an expired COMPILE as a language DECLINE (5 spurious
  declines against a baseline of 0).
- **19 harnesses' `RUN`** compared `got 124` against `want 42` (8 corpus mismatches, 16 in
  `backend_obj`). `test/parity/shared/run_timeout.sh` now owns the rule for all of them.
- **`backend_native_smoke` inside a gate — SOLVED 2026-09-07, it was a RACE, not load**: once the
  smoke kept the linker's first line, the reason read "Undefined symbols for architecture
  arm64" for the same two cases. `scripts/build_runtime_object.sh` emitted the runtime object
  IN PLACE and six gate checks call it, so a mid-gate rebuild truncated the object under a
  sibling's link. It now builds to a temporary, `mv`s atomically, and skips when the object is
  newer than its source and the REAL stage0 (in the gate STAGE0_BIN is the s0cache wrapper).
  Earlier note, kept for the record: red in two of three consecutive full gates
  (passed=372 and passed=400 of 511, every miss "link failed"), 511/511 every time it ran
  alone — the host linker failing under a loaded gate, never the compiler. The smoke now
  retries the link once and keeps the linker's first stderr line instead of discarding it.
`run_all.sh` now copies each failing check's log to `build/gate-failures/`, because the
mktemp result dir is reaped and the summary prints only a tail.

### T.1 Parallelise every per-program loop (the big win)
Each of these iterates independent programs with a private temp file and can fan out with
`find … -print0 | xargs -0 -P "$(nproc)" -n 1 bash -c 'one_program "$0"'` (macOS: `sysctl -n hw.ncpu`),
collecting one result line per program into a temp dir and reducing at the end:
`test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh`, `test/differential/run_differential.sh`,
`test/parity/semantic_analysis/diagnostics_oracles/semantic_internal_diff.sh` (split the oracle TSV into N chunks, one
`parse_report` per chunk), `test/parity/semantic_analysis/diagnostics_oracles/diagnostics_diff.sh`, `test/parity/semantic_analysis/diagnostics_oracles/semantic_acceptance_diff.sh`,
`test/breadth/run.sh`, every `emit_*_parity_smoke.sh` fixture loop, and
`test/breadth/adversarial_differential.py` (a `multiprocessing.Pool` over programs; keep
per-program work dirs — the stage0 wrapper writes `<name>.s0.o` beside its input).
Rules: no shared output path between workers (the reason `run_all.sh` has serial lanes);
`mktemp -d` per program; deterministic ordering of the final report (`sort`) so diffs of
gate logs stay readable; the ratchet baselines must not change.

### T.2 Stop paying z3 where no proof is consumed — EVALUATED, DECLINED 2026-09-06
stage0 has `-no-smt` and `-permissive`, but without a solver every `ensure` on a conditional
FAILS (measured: the std's `max/min/clamp` reject without z3), and `-permissive` changes the
oracle's acceptance — the differential harnesses would then compare against a compiler that
accepts what the real one rejects. Keep z3; the per-program parallelism already recovers the
time (corpus 49 min -> 121 s). Revisit only with a stage0-side verdict cache (§7).
stage0's CLI defaults `enableSMT: true`, so EVERY compile of a program with a contract
shells out to z3 (the corpus showed 8–12 concurrent `z3 -in` processes at ~27 % CPU each).
Add a `-Wproofs=off`-style opt-out to the oracle invocations in the differential harnesses
(they compare exit codes/outputs, never proof verdicts), measure the corpus again, and
keep SMT on only for `semantic_*` and `diagnostics_*` checks whose oracle text depends on
it. Cross-repo item (§7): also cache z3 verdicts by (goal, facts) inside stage0.

### T.3 `run_all.sh` on big hosts
- `gate_jobs_by_memory` already has the Linux branch; its fixed ceiling of 6 workers is now
  the core count (DONE 2026-09-06).
- Re-examine the two serial lanes: keep only checks that write shared paths; give the rest
  private `ELISA_STAGE1_BIN`/`build/` copies (the `~/.cache/k9/r` copy technique).
- Cache hits are already content-hashed; add a `--fast` profile that runs the non-native
  subset (emit_ast, resolve, diagnostics_smoke, diagnostics_diff, semantic_internal,
  semantic_acceptance, global_permissions) — this is the < 5 min inner loop for semantic work.

### T.3b The z3 VERSION (found 2026-09-06 — the single biggest Linux lever)
Ubuntu 24.04's apt z3 is 4.8.12 (2021). One std-including probe spent 37.6 s in `z3 -in`;
the z3 5.1.0 release binary takes 1.5 s on the same query. driver_acceptance went from 3958 s
to under the gate's noise; full gate 4022 s -> 1171 s. `tools/remote_env.sh` refuses to time
against a 4.x z3. GOMAXPROCS is NOT a lever (64 probes at -P32: 23.5 s at 32/4/1).
Under a 32-wide load the same probe costs ~11 s, so z3/std re-proving is still the dominant
CPU term — the stage0-side verdict cache (§7) is the next step if the CPU profile confirms it.

### T.3c The box is a 7.68-CPU cgroup, not 32 cores (found 2026-09-06)
`nproc` says 32 but `/sys/fs/cgroup/cpu.max` is `768000 100000` and every scheduling period
was throttled; vmstat under the 32-wide gate showed 29 % busy with 60-98 runnable. So the
gate is CPU-QUOTA-bound: wall floor = CPU-seconds / 7.68, and the 1171 s of gate2 was already
at that floor. `run_all.sh` now sizes its pool from `cpu.max`. Consequences:
- the "< 10 min on 32 cores" target is re-stated as **< 4600 CPU-seconds per full gate**
  (measured with `cpu.stat usage_usec` before/after; the box prints it per gate run);
- every remaining lever is CPU REDUCTION, not parallelism.

### T.3d The stage0 oracle memo — `tools/s0cache` (landed 2026-09-06)
The per-process CPU profile of a gate (ps sampler): stage0 `elisac` 13006, `elisac-stage1`
5002, `z3` 3702, `clang` 1089 — the ORACLE is half the gate, and its answers to unchanged
questions cannot change. stage0's own build cache serves only successful `-emit obj`; the
gate's stage0 CPU goes to report emitters and to `.neg` rejections, both uncached. The
wrapper memoises (rc, stdout, stderr, -o artifact) keyed on the real binary hash + args +
the include-expanded source closure + ELISA* env, for read-only single-input emit modes only;
rc 0/1 only. `run_all.sh` and `tools/remote_env.sh` route ELISACORE_BIN through it and print
the hit rate. A stage1-only change now re-runs stage1 but not the oracle. Numbers: see the
table (gate4 cold / gate5 warm).

### T.3e The oracle memo was keyed too narrowly — s0cache v2 (2026-09-06)
v1 saved only 7 % (gate4 cold 1501 s / 9923 CPU-s -> gate5 warm 1406 s / 9226 CPU-s, 258
entries for a gate that makes thousands of oracle calls). Two key defects, both fixed:
- **the key carried every `ELISA*` variable**, so the harness-side ones — `ELISA_*_PARITY_OUT`,
  `ELISA_EMIT_NATIVE` and friends, all holding `mktemp` paths — made a whole harness's entries
  unrepeatable. v2 keys on `KEYED_ENV`, the exact `os.Getenv("ELISA…")` list in the oracle's Go
  source, and BYPASSES a call whose environment names a side-effect variable (`*_PARITY_OUT`,
  `ELISACORE_EMIT_LL`, the keep/timing/debug switches).
- **the key carried absolute paths**, so the same probe text written into a hundred per-worker
  `mktemp` dirs was a hundred entries. v2 keys closure paths relative to the input's own
  directory or to `REPO_ROOT`. stage0 prints the source path in diagnostics, so an entry
  stores its output with that path masked and restores the CALLER's path on a hit; a textual
  `-o` artifact is rewritten the same way, and a binary one (obj/bc) is served only when it is
  byte-safe (path absent, identical, or patchable at equal length) — otherwise it recomputes.
- v1 also **never stored a rejection made with `-o`** (no artifact was produced, so the store
  was skipped) — precisely the hundreds of `.neg` fixtures the memo exists for. v2 stores them.
Verified: 30 diagnostics fixtures compiled in two different directories give byte-identical
stdout/stderr/rc from the cache and from the oracle. First instrumented gate: 367 `obj` hits
against 829 misses on a COLD cache (one gate re-asks the same question many times). The
per-mode bypass census also shows what can never be cached: `tests` 411, `interpret` 306.

### T.3f A timeout is not a wrong answer (2026-09-06)
Parallelism made the gate's verdicts load-sensitive: on a host running two gates, programs
that finish in two seconds idle missed a 10–20 s budget, and harnesses compared `got 124`
against `want 42`. One loaded run fabricated 8 corpus MISMATCHes and 16 `backend_obj`
failures, none reproducible standalone. `test/parity/shared/run_timeout.sh` now owns the rule —
expire once, retry with a budget `ELISA_TIMEOUT_ESCALATE` (6) times larger, believe it only
then — and 19 harnesses' `RUN` helpers delegate to it; `differential_corpus.sh` escalates to
180 s on the reproduce path and prints `stage1=TIMEOUT` rather than a bogus exit code.
Related: `test/breadth/run.sh` piped a two-line report into `head -1`, which under `pipefail`
+ `set -e` killed a worker with SIGPIPE and dropped its observation line — rare when the sweep
was serial, frequent under `xargs -P`. It now reads the two lines with `read`, no pipe.

### T.4 Faster seeds for the inner loop — HALF CLOSED 2026-09-06
`ELISA_STAGE1_SEED_OPT_LEVEL=-O0` for iteration; measure gate wall time with an -O0 product
(the product runs slower but the gate is dominated by process spawn and z3, not codegen).
Pin the number in this table. NOTE: this is a SEED-only knob. `scripts/stage1_build_support/self_host_gen2.sh`
invokes the wrapper with no `-O` flag and the wrapper's default is `opt_level=0`, so gen2 and
gen3 are ALREADY -O0 — there is no optimisation lever left in the gate's critical path. Once
`self_host_gen3_smoke.sh` starts at t=0 (see the dispatch order in `run_all.sh`), its 636 s
IS the wall floor, and shortening it means making the compiler itself faster, not the harness.

### T.5 Make the Linux box a first-class gate host (measured blockers, 2026-09-06)
Done on the box, to be landed in-repo: stage0 needs LLVM >= 19 (`LLVMDIBuilderInsertDeclareRecordAtEnd`);
`C.ulonglong` cast in `llvm_exprs_fstring.go` (patched both repos); `z3` must be on PATH;
`self_host_gen2.sh` hard-coded a macOS PATH (fixed: appends `/usr/local/bin` and
`$ELISA_LLVM_BIN_DIR`). Still open:
- the wrapper's link line is macOS-only (`-Wl,-dead_strip`, `-Wl,-stack_size`, `-lLLVM`); a
  shim mapped them to `--gc-sections`/`-lLLVM-21`/`-no-pie`. Land a `uname`-gated branch.
- ~~the runtime object references optional `elisa_native_callback_*` entry points that
  `-dead_strip` drops on macOS but GNU ld rejects~~ FIXED 2026-12-23: the runtime object has
  weak definitions of them, and Linux links no longer pass
  `--unresolved-symbols=ignore-all`, which also let any link that lacked the runtime succeed
  and crash when run.
- ~~stage1's own products abort on x86_64 Linux~~ FIXED 2026-09-06: not an ABI problem —
  `register_target_consts` hard-coded the macOS/arm64 predicates, so every stage1-built
  product took the macOS `MAP_ANON` flag in `elisacore_std/arena.elisa` and its first mmap
  failed (SIGABRT in crt init). The wrapper now exports `ELISA_HOST_LINUX`/`ELISA_HOST_X86_64`
  from `uname` and the backend + `host_platform_name()` read them. `parse_report` runs on
  the box; the gen3 fixpoint and every semantic check can now run there.
- 54 smokes fail in 0 s on Linux: Mach-O assumptions (`nm`/`otool`/`file` shapes,
  `-dead_strip`); gate them on host or port them (plan §6.7).

### T.6 Harness infrastructure
- `tools/remote_gate.sh "<ssh opts+target>" fast|gen3|full` — DONE 2026-09-06: rsyncs both
  repos, reseeds, runs the list with per-check timings (recipe: memory note `linux-gate-host`).
- `tools/remote_run.sh` / `tools/local_run.sh` — detached job runners, one per host, with the
  same verbs (`start NAME 'CMD'`, `wait NAME [SECS]`, `tail`, `ps`, `kill`). Neither ever
  leaves a stale waiter: a job writes `<name>.log/.pid/.rc` under a jobs dir and `wait` only
  polls those files. `wait` is CAPPED AT 110 s because the Bash tool backgrounds any call that
  runs past ~120 s — a backgrounded wait is precisely the stale waiter to avoid; poll again.
- On the Mac the supervisor is a detached `/bin/bash <jobs>/<name>.sh` with a retry loop.
  Two constraints fix that shape: another agent on the host kills anything whose argv matches
  its `ps | rg '[e]lisac…'` patterns (the supervisor's argv names no product, so it survives
  and retries the child), and a `launchctl submit` job has NO TCC access to `~/Documents`, so
  the earlier launchd recipe cannot read this repo at all ("Operation not permitted").
  Env lives in `tools/local_env.sh` / `tools/remote_env.sh`, never in the argv.
- Every harness prints one machine-readable summary line so `run_all.sh` can ratchet on it.

### T.7 The Linux gate host is GONE (2026-09-06 15:00)
Every endpoint of the Vast box refuses or times out; the instance was destroyed with gate5
(the warm-oracle-cache run) still in flight, so the warm wall/CPU numbers for the box are
unrecoverable and the §T table keeps the cold gate4 figures (1501 s wall / 9923 s CPU /
39 FAIL / 64 MB cache) as its last Linux reading. Nothing about the box's findings is lost —
they are all in-repo now (the shim, `host_jobs.sh`, the quota sizing, `s0cache`, the z3
requirement) and re-provisioning is `tools/remote_gate.sh` plus the memory note
`linux-gate-host`. Until a host is re-provisioned, Phase T is scored on the Mac.

Exit criterion for Phase T: a WARM full gate in < 10 min wall AND, on a quota-bound Linux
host, < 4600 CPU-s. **MET 2026-09-06 by gate8: 542 s wall / 3942 CPU-s on the box** (346
checks, 32 failing — all of them the known Linux gaps of §T.5 and §6.7b, unchanged from
gate7, so the speedup cost no coverage). Cold (oracle memo empty) runs are reported
separately; the warm number is the iteration cost. What remains is not throughput work:
the wall is now 92 % critical path, and that path is the compiler compiling itself.
