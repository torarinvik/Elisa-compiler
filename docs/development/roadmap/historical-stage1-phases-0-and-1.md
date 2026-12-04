# Historical stage1 plan: working rules, state snapshot, and Phases 0 and 1

## 0. How to work this plan

### 0.1 The verification chain (unchanged, non-negotiable)

Every landed change goes through, in order:

1. the focused smoke that covers the change (or a new one — see 0.3);
2. `bash test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh` (compile, link, RUN both compilers; MISMATCH
   ratcheted at zero, baseline `test/fixtures/differential_corpus.baseline` = `0`);
3. `python3 test/breadth/adversarial_differential.py` (MISMATCH / O2_MISMATCH / DECLINE /
   PERMISSIVE all ratcheted at zero);
4. `bash scripts/stage1_build_support/self_host_gen2.sh` then `bash test/parity/self_host_gen3_smoke.sh`
   (stage A 5/5, stage B gen3 builds, stage C `gen3.o == gen4.o`, stage D 40 identical runs);
5. `ELISA_GATE_PROFILE=full bash test/parity/run_all.sh` (the ONLY profile a commit may rely
   on — a green partial profile means "I have not broken the obvious things"). The runner
   reported 455 checks on 2026-09-24; the count is tree- and configuration-dependent, so
   record the exact count from each completed run rather than using the old ~330 estimate.

stage0 is the oracle. When stage1 and a fixture disagree, stage0 arbitrates; when stage0 and
a recorded expectation disagree, stage0 wins — unless stage0 is shown wrong by a second
oracle (its interpreter vs its backend, or `-emit iface` fed back to itself), in which case
fix stage0 upstream and record the commit here.

### 0.2 Running without permission prompts

The owner does not want to approve one Bash call at a time. Every multi-step verification is
written as ONE script under the session scratchpad and launched once in the background:

```
S=/private/tmp/claude-501/<session>/scratchpad
cat > $S/job.sh <<'EOF' ... EOF
bash $S/job.sh > $S/job.log 2>&1 &      # run_in_background: true
until grep -q "ALL PARTS DONE" $S/job.log; do sleep 30; done
```

`scripts/elisac_stage1.sh` refuses (rc=2) when any `src/**.elisa` is newer than the product
binary. Every job script starts with `touch "$STAGE1"` after its own seed build, or rebuilds
with `ELISACORE_BIN=$STAGE0 ELISA_STAGE1_BIN=$STAGE1 bash scripts/elisac_stage1.sh --seed`.
Use explicit local binaries (`/tmp/elisac-stage0-*`, `/tmp/elisac-stage1-*`); never mutate
`~/.elisac/elisac` or `bin/elisac-stage1` from a job.

### 0.3 Fixture discipline

A fixture that cannot fail teaches nothing. Every new positive fixture must produce a
DIFFERENT exit code when the suspected wrong lowering is taken (e.g. `score(Leaf(Keyword))*10
+ score(Leaf(Ident))` = 1 correct, 11 if the nested test is skipped). Every negative fixture
must be checked for the INTENDED message, not for rc=1: `undefined identifier ""` at line 0 is
a generated-node signature, not a rejection for the fixture's reason. Compile every negative
fixture under stage0 too — a fixture named `size_of` lexes as reserved `sizeof` and stage0
rejects it for a reason that has nothing to do with the gap.

### 0.4 Where each kind of work lives

| layer | dir | oracle harness |
|---|---|---|
| lexer | `src/lexer/` | `emit_tokens_parity_smoke.sh` |
| parser | `src/parser/` | `emit_ast_parity_smoke.sh`, parser acceptance replay (440/440) |
| semantic | `src/semantic/` | `diagnostics_diff.sh` (strict text), `semantic_acceptance` 574/574, `semantic_internal.baseline` 0/3178, `diagnostic_columns_smoke.sh` |
| backend | `src/backend/` | `backend_native_smoke.sh`, `differential_corpus.sh`, `stage0_backend_recorder/be_replay_strict.py` (331/331 reachable) |
| driver | `src/driver/` | per-mode `emit_*_parity_smoke.sh`, `project_*_smoke.sh`, `cli_includes_smoke.sh` |
| runtime | `elisacore_std/` (VENDORED) | `scripts/check_runtime_drift.sh`, `self_host_runtime_smoke.sh` |
| wasm | `scripts/interop_packaging/wasm_build.py` + `elisacore_std/wasm_component_runtime.elisa` | `wasm_smoke.sh` |

---

## 1. State snapshot (2026-09-05)

### 1.1 Standing numbers — MEASURED

| metric | value | source |
|---|---|---|
| parity gate | ~330 checks green at `7f497899` | commit message |
| self-host | gen3.o == gen4.o byte-identical; 40/40 deterministic runs | bv5 this session |
| differential corpus | MISMATCH baseline 0; driver acceptance bare 9 / withstd 0 | `test/fixtures/*.baseline` |
| backend oracle | 331/341 lowered; the 10 are stage0-CLI-unreachable | `docs/PORTING_GAPS.md` 2026-09-01 |
| emit modes | 24/28 fully; `ir` partial; `semantic`, `facts`, `serve` missing | `cli_emit_mode_supported` |
| CLI subcommands | 9/10 fully; `easm-lint` void/no-param subset only | `subcommand_is_unimplemented` returns false for all |
| diagnostics | text stage0-exact, path+ORIGINAL line; columns: 3 agreeing / 148 pending / 0 diverged (2026-08-18) | `diagnostic_columns_smoke.sh` |
| `pos_at_line` (line-only synthesized nodes) | 86 sites in `src/parser/` | grep |
| emit ratchets (of 56 corpus) | fmt 32, doc 45, lowered 33, progress 47 | `test/fixtures/emit_*.baseline` |
| easm-lint differential | 130 agreeing / 782 refused / 0 diverged | `docs/PORTING_GAPS.md` |
| `-emit unsafe` | 40/40 report parity; audit half 40 agree / 16 disagree, UNGATED | memory + smoke header |
| `-emit interpret` | 18 identical + 2 known stage0-interpreter bugs | `EXPECTED_DIVERGENT` |
| effects suite | 48 pos / 35 neg / 39 IR / 14 native | this session |
| compile CPU baseline | 66.5 s | `test/fixtures/compile_cpu.baseline` |
| semantic gate | **default ON** (`ELISA_STAGE1_NO_SEMANTIC_GATE` disables) | `semantic_gate_enabled` |
| `<fmt-*-todo>` markers | 9 sites in `emit_fmt_expr.elisa` | grep |
| TODO/FIXME in `src/` | 13, all the fmt markers plus comments | grep |
| xfail cases | **none** (`find test -name '*xfail*'` empty; `bbb89bcd` promoted the last) | find |

### 1.2 What is genuinely DONE (do not re-audit)

Backend lowering for every CLI-reachable construct; driver CLI (`-o -emit -O0..3 -filter
-target-triple -link -L -l`); include expansion in the driver (byte-identical deps over the
509-file closure; the CLI compiles itself unaided); `build|run|test|bench`, `init`,
`init-lib`, `project view|deps|abi-lint`; `header`/`unsafe`/`c-archive`/`interpret`/
`test-runner`/`tests`/`benches`/`fixtures`/`test`/`packed`/`c-bind-check*`/`pymodule*`; AST
spans (`Ast::Pos`); `.elisair` v2 reader (254/254) and writer for the closed subset; SoA
(all five corpus files); nested variant sub-patterns (both flavours); payload error unions;
sealed hierarchies over the AoS store with typed commons; `__drop__` destructors; static
zero-overhead effect handlers with declaration-identity checking on both lowering paths; the
sret-attribute nondeterminism (`7f497899` stage D gates reproducibility); WASM modules and
components; `-g` DWARF and `-Wperf`; overflow-safe semantic proof arithmetic (13 commits on
09-04).

### 1.3 Standing DELIBERATE decisions (re-opening one is a policy call, listed in §8)

- bare `x = v` is a DECLINE, not stage0's lowering (which compiles into an infinite loop);
- packed `common:` fields are INLINE in stage1, SIDE TABLE in stage0 — self-consistent,
  documented in `codegen_stmt_match.elisa` ~460; blocks `-emit packed` byte parity;
- `-Os`/`-Oz` rejected (no size-pipeline parity to hold them to);
- `host_platform_name()` is the constant `"macos"` (`project.elisa:937`);
- JSON *syntax*-error text is not Go's character-level wording (unknown-FIELD text IS exact);
- `_axpy` internalization: stage1 internalizes non-main functions eagerly, stage0 leaves it
  to -O3; agree at matched -O3;
- stage1 accepts qualified installs `can A::Tick with A::H:` that stage0's parser rejects
  (superset, `q3`);
- stage1 rejects `handler H() for A.Tick:` even when never installed; stage0 accepts until
  installation (this session, per the owner's `::` instruction);
- the `arms.count > 32` exhaustiveness bail is UNSOUND — never re-adopt;
- SMT/Z3 is out of scope (`docs/compiler/stage1_scope.md`); stage1's proof checks are heuristic.

### 1.4 Uncommitted work in the tree (commit FIRST — §2.0)

`src/parser/effects/parser_effect_identity.elisa`, `src/parser/expressions/parser_expr_ops.elisa`,
`src/parser/statements/parser_stmt_control_blocks.elisa`, `src/semantic/effects/abstract_effects/check_abstract_effects.elisa`,
`test/parity/effects_and_concurrency/effects/effect_handler_stage1_smoke.sh` (+5 `run_negative` lines) and five new
fixtures under `test/fixtures/effects/` (`handler_{qualified,toplevel,dotted}_head_other_module`,
`dotted_module_{effect_install,handler_target}`). Verified green through the full chain in
this session (bv5). `docs/effect-system-fix-status.md` is gitignored by design; its
contents are mirrored into §3.1 of this file so the record is not lost.

---

## 2. Phase 0 — housekeeping (hours)

### 2.0 Commit the effect-identity work
One commit, message carrying the five silent wrong answers it closes and the deliberate
stage0 divergence. Evidence line: `effect_handler 48/35/39/14; gen3==gen4; stage D 40/40`.

### 2.1 Re-baseline the full gate
Run `ELISA_GATE_PROFILE=full bash test/parity/run_all.sh` on the current committed tree and
record the exact count and result. The 2026-09-24 attempt enumerated 455 checks on commit
`5310488b` but stopped at the driver-acceptance and compile-time failures recorded in §M.5;
the later `77a20a6b` interning optimization has not received a completed full-profile run.
Keep 455 as a measured point, not a permanent expected count. Any red check is triaged with
the stale-gate-rot discipline: of five red gates that looked like rot, THREE were real bugs.
Never relax an assertion without building the pre-change tree in a `git worktree` (never
`git stash`) and proving the behaviour changed for a reason you can name.

### 2.2 Fix the documentation that is now WRONG
- `README.md:56-62` says the semantic gate runs only under `ELISA_STAGE1_SEMANTIC_GATE=1` and
  that self-hosting is therefore incomplete. The gate is default-on; the env var is now
  `ELISA_STAGE1_NO_SEMANTIC_GATE`. Rewrite the paragraph.
- `docs/compiler/stage1_scope.md` lists `header`, `c-archive`, `interpret`, `test`, `tests`, … as
  out of scope; all are implemented and gated. Rewrite it as "what parity is claimed" +
  "what is deliberately not claimed" (the §1.3 list) — it is currently read by new sessions
  as permission to skip work that exists.
- `docs/PORTING_GAPS.md` Part 2 is flagged "NOT re-measured"; §5–§6 below supersede it.
  Either delete Part 2 or replace it with a pointer here once §5 is re-measured.
- `docs/backend_port_notes.md` §"Struct-composition gaps" is fully closed; mark the header.
- `scripts/check_runtime_drift.sh` defaults `ELISA_CORE` to `../../Go projects/Elisa-core`.
  Confirm that IS the canonical Elisa-core checkout now (several smokes use the same
  default) or point both at the real one; a wrong default makes the drift guard exit 2
  ("not found") which reads as "in sync" to a skimmed log.

### 2.3 Refresh the memory notes that are stale
`stage1-drop-in-replacement-gap`, `emit-mode-port-order`, `nested-variant-subpattern-gap`,
`soa-subsystem-scoped`, `stale-gate-rot` (recursive-enum item), `export-fn-wrappers-not-
emitted` all carry numbers superseded by 09-01..09-05 commits. Update in place, do not
duplicate.

---

## 3. Phase 1 — correctness and stability (weeks 1–3)

Ordered by severity: silent wrong answers → permissive acceptance → over-rejection →
leaks → declines.

### 3.1 Effect system — finish the identity model (parser-level rewrite → real resolution)

Status MEASURED this session. What remains, from `docs/effect-system-fix-status.md`:

**3.1.1 Overloads, local shadowing and module aliases in helper selection.** Helper
selection is still a parser-level rewrite over side tables (`__effect_*`, `__handler_*`
annotations keyed by sentinel lines 39000000xx). Identity is now checked for qualified and
same-terminal names in separate modules. NOT yet checked:
- an overloaded helper name where two arities/signatures exist in the same module;
- a local variable or parameter named like a handler (`q5_local_named_like_handler` passes,
  but only the value position was probed — not a call position);
- `module A as B` style aliases (grep the parser for alias support first; if aliases do not
  exist in the language this item is void).
Approach: extend the probe matrix in `/tmp/elisa-probe*` (q1–q5, p1–p10, r1) with one program
per shape, stage0 as oracle, fix identity resolution in `parser_effect_identity.elisa` for each
divergence, pin each as a `run_native_result` or `run_negative` line. Files:
`src/parser/effects/parser_effect_identity.elisa`, `parser_expr_ops.elisa` (`handler_operation_callee`,
`handler_effect_head_matches`), `parser_stmt_control_blocks.elisa` (`consume_can_handler_clause`).

**3.1.2 Dedicated frontend diagnostic for "generic helper, no compatible handler".** Today it
reaches an actionable backend decline (`abstract effect specialization mismatch` with the
line). stage0 has no equivalent feature yet, so the wording is stage1's to choose; add a
`DiagnosticKind` (via `tools/new_diagnostic.sh`), raise it in `check_abstract_effects.elisa`
where the `__effect_clone` rows are validated, and remove the backend fallback only after a
negative fixture pins the new message.

**3.1.3 Wording parity with stage0 for mismatched operation heads.** stage1: `abstract
effect operation Tick.ping does not match the active handler specialization`; stage0:
`abstract effect operation A.Tick.ping requires an installed handler` + `undefined identifier
"A.Tick"`. Decide whether to adopt stage0's two-message shape (it is what
`diagnostics_diff.sh` will demand once stage0 gains the feature) — see §8. If yes, the head
text is already recovered (`handler_effect_head_text`), so it is a message change plus
fixture updates in `effect_handler_stage1_smoke.sh` (`run_negative` greps).

**3.1.4 `M::Unknown.member()` emits no semantic diagnostic.** Not effect-specific. stage1
reaches a backend decline; stage0 says `undefined identifier "M.Unknown"`. Add the check in
`resolve_expr_walk.elisa` where `Expr.Scope` heads are resolved: a known module + unknown
member is `UndefinedName` with the qualified spelling. Pin with a diagnostics fixture.

**3.1.5 Nested-module function by bare inner name declines (`p4`/`p10`).**
`Outer::go()` calling `Inner::run()` where `run` installs a handler and calls `Tick.ping()`
declines with `backend could not produce a linkable unit; declined 1: go@N (call expression)`;
stage0 returns 6. Suspect: the callee lookup for `Inner::run` from inside `Outer` resolves the
scope head against top level rather than the enclosing module (`codegen_scope.elisa`
overload/index-of-function paths; compare `b746d6bf` "a generic in a module calls its own
module's members" and `e377b1de`). Bisect with `ELISA_DBG_DECLINE=1` (prints `DROPPED <fn>`),
then a probe WITHOUT effects (`p10_nested_module_plain` already exists and declines the same
way — so effects are innocent; fix the plain case first).

**3.1.6 Eager clone generation → reachability-driven, minimal captures.** Today every
eligible installation generates clones. Correct but wasteful, and the "generated-name storage
capacity heuristic" has never been stress-tested. Two tasks:
- a stress fixture: 200 installations × 5 helpers × 3 nesting levels, compiled with
  `-emit llvm`, assert no duplicate hidden names and no truncation (grep `__handler__`
  count vs expected); run under `ELISA_STAGE1_NO_SEMANTIC_GATE=` unset;
- then, only if measured cost matters, walk the call graph from `main` and exported
  functions before cloning. Keep the ordered capture ABI (entry, helper-to-helper, operation
  call) identical; `run_zero_overhead_ir` checks are the regression net.

**3.1.7 Cross-repo: stage0 lacks effectful-helper specialization.** stage1 is AHEAD of the
oracle here; every effect fixture that uses a generic effectful helper has no stage0 answer.
Owner decision (§8): port to stage0 (Go) so the differential oracle covers it, or accept that
`effect_handler_stage1_smoke.sh`'s native-result checks are the only truth for that subset.

### 3.2 Callee-side drop of by-value moved parameters — CLOSED (`1f6db0c0`, 2026-09-02)

Landed before this plan was written; the "blocks the fixpoint" claim in `e3344c92` was
withdrawn in that commit (gen3.o == gen4.o with the parameter site wired). The real blocker
had been arming a cleanup for `self` inside `__drop__`, fixed with stage0's
`isOwnDropReceiver` guard. Nothing to do.

### 3.2b Packed stores — CLOSED 2026-09-05 (three fixes)

Found while chasing §6.3. (1) a declared `X.Store[Local]` local never became the ACTIVE
store — every such program aborted in `ctx_packed_store_read_variant_sparse_tag`; fixed in
`emit_statements` by threading a runtime copy so a declaration publishes itself to its
successors. (2) auto-promoted enums were over-rejected (`def make() -> Tree: return
Tree.Leaf(…)`): stage0's rule is that the SIGNATURE mentions the type; implemented in
`check_packed_constructor_path` with `collect_type_identifiers`. (3) `-emit packed`
classified every AoS common as side-table; now reports the real placement. Pinned by
`test/differential/cases/packed_stores_and_hierarchies/packed_{declared_store_local,implicit_store_escape}.elisa`.
Memory: `packed-store-activation-and-adt-ergonomics`, `stage0-private-tmp-empty-object`.

### 3.3 PERMISSIVE gaps (stage1 accepts what stage0 rejects) — no gate sees these

All RECALLED; re-measure each with the two-line fixture in its memory note before starting.

**3.3.1 `defer function` + cleanup-requiring local.** stage0's rule is scope-DEPTH
(`analyzeDeferStmt`: `currentNonGlobalScopeDepth() != 1`), stage1's is syntactic nesting
(`check_defer_rules.elisa`). Needs a recursive "type requires cleanup" predicate: darray yes,
fixed array no, struct yes-if-any-field-does; UNMAPPED: dstr, dict, set, generic
instantiations, nested/optional containers. Measure each unmapped shape against stage0 first
(a 7-row table exists in the note; extend to ~15 rows), implement the predicate to match the
table exactly, decline nothing outside it. Safety fact: cannot break self-host (stage0
compiles `src/` today). Do NOT add to `adversarial_differential.py` until fixed (PERMISSIVE
is ratcheted at zero).

**3.3.2 Typestate call-site check.** `T[?]`/`T[&]` lower like stage0 (gated on
`__aggregate_state`), but `read(h)` with `h: Holder` where `read` expects `Holder[&]` compiles
under stage1 and stage0 rejects with `argument 1 to "read" expects Holder[&], got Holder[?]`.
Semantic-layer work: a state lattice per struct declared with states, a per-binding current
state (constructor → `?`; a narrowing operation → `&`; measure stage0's transition rules by
probing), and a call-argument compatibility rule. Keep the marker gate; do not re-decline the
annotation.

**3.3.3 Recursive enum auto-packed still needs a store at the CONSTRUCTOR — NOT REPRODUCIBLE
2026-09-06.** Measured on the Mac with a fresh seed: `n: Node = Node.Leaf(42)` inside a
`region r:` (and the same inside a `match` scrutinee) is REJECTED BY BOTH compilers with the
same rule — stage0 `error: packed enum constructor Node.Leaf requires an active in Node.Store:
scope or explicit new[Node.Store]`, stage1 the same text with the constructor name quoted and a
`path:line:` prefix; outside a region both reject earlier (`new` needs a region). A builder
`def leaf(v) -> Node: return Node.Leaf(v)` called from a region is accepted by both. So stage1
does NOT exempt bare construction; the claim below was stale. Residue: the quoting/position
wording, which no fixture exercises (diagnostics_diff is byte-exact on 375). Original text:
stage0
auto-promotes a recursive enum to packed and demands a store at construction (exempting only
`match`); stage1 exempts both, so `Node.Leaf(42)` bare is accepted. The compiler's own AST
enums are auto-promoted and constructed everywhere, so a naive narrowing stops the self-host.
Read stage0's `analyzer_packed_store_implicit.go` for the exact rule (there must be an
implicit-store or module-scope exemption that keeps `src/` legal), mirror it in
`parser_types_aggregate.elisa` (`record_recursive_enum`, `__declared_packed`), fixture both
directions.

**3.3.4 `-emit unsafe` strict audit: 14 permissive / 2 strict, UNGATED.** The report half is
exact (40/40, EXTRA=0). The AUDIT half — which programs stage0's `EnforceUnsafePermissions`
FAILS — disagrees on 16/56. Two causes: a `take_result` effect-signature error in
`elisacore_runtime_concurrency.elisa` every std-including fixture inherits (stage0's
`618ce2b8` fixed the argument-position half; the VARIABLE-assignment-with-generic-return path
is still open upstream), and genuinely ungranted unchecked indexes (`view_index.elisa:14`).
Work: (1) build the requirement table the note specifies — a per-function REQUIRED-capability
set recorded by the same walk that reports violations, NEVER in `table.diagnostics` (the
diagnostic-path attempt wrongly rejected two valid programs); (2) implement the 5 AST rules
from `test/parity/unsafe_permission_model_probe.py` in the semantic layer over that table;
(3) add an audit gate `unsafe_audit_parity_smoke.sh` that compares stage0 `-emit unsafe` exit
status with stage1's strict verdict over the 56-fixture corpus, ratcheted from 40 agree;
(4) close the std `take_result` case upstream (stage0 `AssignableTo` through the variable
path) so the 14 permissive files can be arbitrated.

**3.3.5 Write-through-ref (OVER-rejection, the opposite direction).** `r: i64& = get_ref()`
where `get_ref() -> mutable i64&`, then `r <- 99`: stage0 writes through (99), stage1 rejects
`cannot assign to immutable local 'r'`. The naive skip would newly PERMIT writes through a
genuinely readonly ref (`get_readonly_ref() -> i64&` — stage0 rejects). The bounded fix from
the note: one more side table of the shape `collect_mutable_ref_params` already builds, keyed
by function NAME (`mutable_ref_return_fns`), threaded `resolve_declarations → check_function →
gather_mutability`; a VarDecl whose initializer is a DIRECT `Expr.Call(Expr.Ident(fn))` to a
listed function routes to `skip`. Every other initializer shape stays strict. Backend already
implements the store (`codegen_stmt_assign_flow.elisa` ~570–604). Fixtures: both programs
above, plus field-access and `&x` initializers to prove nothing else loosened.

**3.3.6 Chain-resolver Optional asymmetry** (`codegen_place.elisa`: `struct_chain_type`
handles a Ref-to-Optional pointee, `struct_chain_address` has no case). No reachable fixture
has ever been found; stage0 rejects the natural route. Do NOT fix blind. Re-probe once per
quarter with any new non-null-narrowing form; if a stage0-accepted fixture reaches it, add
the address case and pin it.

### 3.3.7 region-block return escape — CLOSED 2026-09-06 (return shape); store shape OPEN
stage0 rejects `return xs` where `xs` is an owned container declared inside an enclosing
`region NAME:` block, with TWO findings in this order: at the returned name, `value allocated
in region "r" escapes via return; the region is freed at scope exit. Copy it into a
caller-provided region param (def f[@r] ... -> ... @r) or a longer-lived region first`; at
`return`, `cannot return value: region dependency facts include local region "r"`. Measured
edges (one probe per row): a `return xs if c else xs` yields only the second; a local declared
OUTSIDE the block is fine; a struct value is fine; the innermost region is named; a `@r`
return type is region-polymorphic and allowed. `check_region_return_escape.elisa` implements
exactly that sound subset (owned-container return type; owned-container local declared in an
enclosing region of the same function; bare name / parens / both-arms `if`). Two traps it cost:
a `-> table` value block may list only MUTABLE captures (the immutable `nesting` param is
visible without being listed), and `xs: mutable darray[i64]` parses as `Unary(Mutable, …)`, so
the container helper sees nothing until the prefix is peeled — the check was silent on every
fixture until then. Fixtures `region_return_escape`, `region_return_dependency` (.pos/.neg).
OPEN sibling: `out <- xs` (store into an outer AUTO region local) — stage0: `value in region
"r" is stored into longer-lived region "__auto_173"; …`. The `__auto_N` id is stage0's
internal numbering; a byte-exact message is not reproducible, so it needs an asserted
divergence in diagnostics_diff or a stage0-side spelling change (§7). Not attempted.

### 3.4 Semantic over-reporting — re-derive the method, then close the residue

RECALLED as "3867→642 findings where stage0 makes none", and the note itself says the number
is not reproducible today: on the compiler's own source stage1 printed 0 and stage0 printed
223 WARNINGS (stage0 prints warnings on STDOUT; large-input warning output was not
reproducible run to run — its own bug, §7.3). Plan:
1. rebuild `build/parse_report` (it is stale unless rebuilt via the sourced script) and run
   the semantic replay over `src/ + elisacore_std/ + test/` with stage0 on the same inputs,
   diffing per (file, kind, line);
2. cluster by `DiagnosticKind`; the last known cluster is docs/119 E4 "through a call" over
   reference parameters;
3. fix cluster by cluster; each fix needs `semantic_internal.baseline` (0/3178) and
   `diagnostics_diff.sh` green, and the bootstrap deadlock recovery note applies (a gen2
   whose new diagnostic rejects the compiler's own source cannot be promoted).

### 3.5 Silent-wrong-answer hunting — keep the two oracles running

Not a bug list; a standing activity that has found every serious defect here:
- extend `test/breadth/adversarial_differential.py` generators along INTERACTION axes (defer
  × loop × break/continue × index compound-assign × ref-returning call found the defer gap;
  single-construct passes had stopped yielding);
- run the differential at -O0 AND -O2 (a RowId i32/i64 mismatch segfaulted at -O0 while -O2
  produced the right answer);
- add the two-compiler `parse_report` probe for any semantic change (it found five bugs
  hiding behind each other);
- for any emitted CODE mode (test-runner, c-archive, pymodule), build and RUN the output;
  byte parity said 52/52 while the runner did not compile.

### 3.6 Nondeterminism — confirm closed, keep the gate

`c0e0bcb4`/`be55ddbb` recorded a 1-in-8 flake in gen2-built compilers (prologue slot order
in functions threading a hidden store/arena). `7f497899` replaced the probe with stage D of
`self_host_gen3_smoke.sh` (40 runs of a 200-field by-value struct, over the 1024-byte
indirect-return threshold) and attributes the cause to the sret-attribute decision, fixed
alongside `aef24a13`. Verify once more by running stage D 200 times in a background job
(`for i in $(seq 200)` over the same program); if any object differs, reopen with
`objdump -d` on the differing function.

### 3.7 `self_host_gen3_smoke.sh` order-sensitivity

`e3344c92` notes gen3 can report a spurious mismatch when run AFTER other parity gates
(different gen3 size for identical source). If still reproducible after `7f497899`: the
suspect is a shared `build/` artifact or the seed being refreshed mid-run by another smoke
(`elisac_stage1.sh` line 233 comment). Fix by giving the smoke its own `mktemp -d` product
and refusing to share `bin/elisac-stage1`; pin with two consecutive runs in `run_all.sh`.

### 3.8 The five gate checks that are red on `main` today (measured on a clean HEAD worktree)

Each fails identically with and without this session's work, so none is a regression — but
the gate is not green, and the plan's exit criterion needs it green. Triage each with the
stale-gate-rot discipline (three of five red gates were real bugs last time):

- **`differential_corpus` — 5 declines vs ratchet 0**: `lmut_threading_value`,
  `assert_by_min_i64`, and three effect `.neg` fixtures (`handler_implementation_access`,
  `operation_effect_row`, `via_operation_effect_row`) where stage0 ACCEPTS and stage1 rejects.
  The effect ones are stage1-stricter-than-stage0 by design (§1.3) — decide whether the corpus
  should exclude `test/fixtures/effects/*.neg.elisa` (it already excludes `*.xfail.elisa` and
  `repro/`) or whether the ratchet baseline records them by name. The two non-effect ones need
  a real look.
- **`emit_ast_parity` — 1/135 differs.** Identify the fixture; likely a new AST node the
  summary printer does not know.
- **`global_permissions_smoke` — 6 checks**: "produced no stage0 Global diagnostic to compare"
  — the ORACLE side is empty, so stage0 may have changed its Global-permission wording or the
  fixture no longer triggers it. Re-measure stage0 first.
- **`semantic_acceptance_diff` — 2 lines**: `TestAnalyzeRejectsUsingNestedStructViewAliasEscapingRegion`,
  `…MoveAsEnumBoundIndexedAliasEscapingRegion` (stage0 rejects, stage1 accepts = PERMISSIVE).
  Real gaps in region-escape analysis for view aliases.
- **`semantic_internal_diff` — 1**: `extern mutate() -> i64 can[Unsafe2.SegmentMutation]`.
- `opt_pipeline` passes standalone on both; its gate failure is parallel-load flakiness
  (segfault under memory pressure). Treat as harness, not compiler, unless it reproduces alone.
