# Historical stage1 plan: Phases 2 to 4, cross-repository items, and sequencing

## 4. Phase 2 — the driver becomes the whole CLI (weeks 3–6)

Goal: `scripts/elisac_stage1.sh` shrinks to "find the binary and exec it". Today it is 1004
lines of bash + Python and still OWNS: include flattening (default path), the `#line`/offset
map for `-emit fmt`, `# smt` header detection, linking (`-emit exe`, `run`, `test`,
`c-archive` via `emit_c_archive.py`), `-emit wasm` (`wasm_build.py`, 769 lines), and the
`pymodule-so` build (`python3-config` discovery).

### 4.1 Make the driver's include expansion the DEFAULT path
RE-SCOPED 2026-09-06 (steps 1-2 below are DONE: `cli_includes_smoke` check 5 asserts the
driver-flattened and wrapper-flattened objects of `src/driver/elisac.elisa` are byte-identical,
and it passed in every Mac gate today; the blank-line cause in its comment is fixed; step 4 is
done too — `source_has_header` scans 8 lines). What step 3 actually has to move, measured
from `scripts/elisac_stage1.sh` lines 545-575 and 960: the wrapper's flattening has THREE
side-products the driver must own before `flatten_includes` and its Python can go:
- `ELISA_STAGE1_SMT` — set from the ORIGINAL file's header; the driver can scan the head of
  its own expanded buffer (the root file comes first), so this is a one-liner;
- the trusted-std marker (`runtime_std_enabled`) — decided from the FLATTENED unit's CONTENT
  (`def arena_alloc(` present); the driver has the expanded buffer, same one-liner;
- `ELISA_STAGE1_OFFSET_MAP` for `-emit fmt|lowered|iface` — stage0's synthesized
  `__auto_<offset>` names index into ITS buffer, which carries a `#line <n> <abs path>\n`
  directive at every file start and resume (length 6 + digits + 1 + path + 1) plus a
  newline guard after a spliced file; the wrapper's Python computes ascending
  `flatoff:delta` pairs. The driver's `expand_includes` already walks the same tree in the
  same order (it emits a `FLAT:ORIG:PATH` LINE map at exactly those points), so the offset
  map is the same walk accumulating byte deltas instead of lines — port it there, publish it
  the way `ELISA_STAGE1_LINE_MAP` is published, and pin it with `emit_fmt_parity_smoke`.
DONE 2026-09-06 (first half): `expand_includes` now accumulates the byte delta and publishes
`ELISA_STAGE1_OFFSET_MAP` itself; the raw driver and the wrapper route are byte-identical on
all 22 include-bearing fixtures x {fmt, lowered, iface} (66/66; one was 98 lines apart before).
Measured against stage0 on the compiler's own 509-file closure (the only input with non-ASCII
text): aligning every `with arena __auto_N` site by its preceding line, the driver's map agrees
with stage0 at every common site, while the WRAPPER's Python map is wrong at 8 of them — it
advanced its flat offset by `len(line)` on a `str`, i.e. by CHARACTERS, where stage0 counts
BYTES, so every em dash (3 bytes) in a comment put it 2 bytes behind. A pre-existing wrapper bug
that no fixture could see (they are ASCII); the port fixes it. (A first comparison showed a
constant +618 at the last six sites; that was the two outputs coming from different versions
of the source — a debug hook added between the runs — not the map.)
**DONE 2026-09-06** — certified by a clean full gate, 345/345 in 23m51s (was 32 min). Details: `flatten_includes` and its Python are gone;
the wrapper hands the driver `-o OUT SRC` on the CLI door with the mode in env for EVERY mode
(cli_request leaves ELISA_STAGE1_EMIT alone unless `-emit` is given, so no mode split was
needed). Through the flipped wrapper: cli_includes 18/18; emit_fmt parity 62 -> **77**
byte-identical and emit_lowered 76/158 (both ratchets raised); iface 124, tokens 281, ast 136,
doc 105/158, header OK, deps 606, stage1_product OK; **gen3 fixpoint + 40/40 in 5m23s against
~12 min** (no interpreter spawn per compile). ONE regression, fixed the same hour: the wrapper
had grepped the ORIGINAL file for `# smt` and exported the bit; the driver's 8-line fallback
scans the EXPANDED buffer, where a withstd probe's header sits after the std, so
`contract_ensure_result_void.neg` was accepted — cli_request now reads the root's own head.
With the fix: driver_acceptance OK in **161 s** inside the gate (it was 698-1032 s on the Mac
before the flip — every one of its ~700 probes paid the Python interpreter spawn).
The first full gate through the flipped wrapper (27m27s against 32 min) failed 4 of 345,
every one understood and closed the same hour: `emit_annotated_list` and `emit_test_run` —
on the CLI door an output path routes a report INTO that file, and the wrapper handed the
listing modes `-o /dev/null` (stage0 refuses `-o` for them), sending the whole listing into
the void; the wrapper now passes no `-o` for exactly those modes. `pymodule_python_bin` —
it asserted that PYTHON_BIN reaches the flatten step, which no longer exists; retargeted to
what still holds (manifest from an including source; both python spellings accepted).
`backend_native` — 139 "link failed" in the gate, **511/511 standalone** under the fixed
wrapper: load or the pre-fix wrapper. A clean certifying gate follows.
Candidate follow-up, NOT done: the strict/unsafe/proofhole/global headers are read from the
expanded buffer too (they were before the flip as well); measure whether stage0 reads them
from the original file and, if so, move all five to the root's head together.
The flip as it was scoped, for the record: scoped 2026-09-06 from the wrapper's invocation block (lines 915-975) and
the driver's `main` ("TWO front doors, ONE compile path": `cli_request` builds exactly the
buffer `read_all` would have produced): today the wrapper materialises a REQUEST FILE — the
`-o` path line plus the FLATTENED SOURCE BYTES — and feeds it to `$BIN` on stdin inside
`run_stage1_driver_guarded`; every option other than the source rides in `ELISA_STAGE1_*`
env, which the flip does not touch. So, for the modes the CLI door accepts
(`cli_emit_mode_supported`: obj llvm bc tokens ast iface fmt deps deps-json doc header
pymodule pymodule-c test…), replace `"$BIN" <"$stage1_request"` with
`"$BIN" -emit "$emit_mode" -o "$out" "$src"` inside the SAME guard (RSS monitor, env, exit
status unchanged); keep the request path only for the modes the CLI door does not take
(interpret, c-archive, tests/benches/fixtures); then delete `flatten_includes`, its Python,
`$flat.map`, the OFFSET_MAP env line, and the `# smt` / `def arena_alloc(` greps (the driver
decides both from its own expanded buffer: `source_has_header` scans 8 lines,
`runtime_std_enabled` checks the buffer before the env). Verify with cli_includes check 5,
every `emit_*_parity_smoke`, gen3 (the seed is built THROUGH the wrapper), and the full gate.
The driver's `expand_includes` is byte-identical to stage0 on six real graphs and compiles the
compiler unaided. Blocker MEASURED: 3 of 22,548 symbols differ because internal loop-lambda
names embed a LINE NUMBER and the two flattenings number lines differently. Steps:
1. make lambda/loop-body symbol names derive from the ORIGINAL (file, line) via the
   `FLAT:ORIG:PATH` map the driver already carries (`ELISA_STAGE1_LINE_MAP`), so both paths
   produce identical names;
2. assert byte-identical objects for `src/driver/elisac.elisa` via both paths
   (`cli_includes_smoke.sh` already has the shape);
3. flip the wrapper to pass the ORIGINAL file and delete `flatten_includes` + the Python;
4. keep `# smt` detection in the driver (it already has an in-compiler fallback that must
   stay bounded — do not scan 11 MB per generation; scan the original header only).

### 4.2 Re-key the report emitters off (file, line) or token index
STEP 1 + 1b DONE 2026-09-07 — certified: full gate 345/345 in 21m25s, the first fully green gate
since the runtime-object race was fixed. Details: 1b threads the offset through
the ten decl-level helpers that took a bare `line: u32` (their callers hold a Pos); callers
that hold only a line (a computed one, or an `Ast.Annotation`, which carries no offset) pass
0 and take the line fallback. Same numbers as step 1 at every ratchet and 292/292 on the self
source. One trap cost an hour: the file-wide rename rewrote the helper's OWN three fallback
lines into calls to itself, and every fallback path recursed forever (96 % CPU, no output);
recorded in memory. Step 1 as recorded: `emit_ast_range_at(tokens, line, offset)`
binary-searches the token at the node's byte offset, walks back to the first non-layout token
on that token's line, and extends as the line helper does; offset 0 (generated) falls back to
the line. 26 call sites carry `<pos>.line, <pos>.offset`; the fmt emitter's global
`fmt_stmt_line` gained a `fmt_stmt_offset` twin set at its five assignment sites; the six
decl-level helpers that take a bare `line: u32` are unchanged (step 1b). Byte-preserving by
measurement: all emit ratchets at exactly their prior values (fmt 77, lowered 76, iface 124,
doc 105, header exact, ast 136, tokens 281, test-runner 129/0, annotated-list OK) and the
compiler's own source 292/292 auto-region sites against stage0 on the SAME source (the first
comparison used a stale stage0 output and read as 999 lines of difference — the input was the
file being edited). Measured before: ONE helper is the line key — `emit_ast_line_range(
tokens, line)` in `elisac.elisa` (a linear scan from token 0 for the first token on `line`,
then a bracket-depth walk to the depth-0 colon or newline) — with 50 call sites (21 pass a
bare `line`, the rest `<pos>.line`), plus `emit_ast_line_end`. `Ast::Pos` already carries
`offset`/`end_offset` (pos_of_token) and `Lexer::Token` has `start`, so the key can be the
statement's byte offset with a binary search over `tokens[i].start`; generated nodes
(`pos_at_line`: offset 0) keep the line fallback; literals carry no Pos at all
(`IntLit(value)`), which is why the emitters scan a statement's tokens for a matching literal
— that part stays. The stop condition `stop_token.line != line` becomes "not the start
token's line", which survives `#line` renumbering. Step 1 (this refactor) changes NOTHING
observable today and is guarded by the four emit ratchets (fmt 77, lowered 76, doc 45, iface/
header exact) and test-runner 129/0/160. STEP 2, MEASURED 2026-09-07 (env-gated, default unchanged): with ELISA_STAGE1_LINE_DIRECTIVES=1
`expand_includes` splices stage0's `#line <n> <abs path>` at every file start and resume (plus
stage0's newline guard), and the driver's expanded unit is BYTE-IDENTICAL to stage0's expansion
of the compiler's own 509-file closure (13,068,558 bytes, 1051 directives — the model of stage0's
Go rules first disagreed by 524 bytes, which was the model testing the last appended PIECE for a
trailing newline instead of the buffer; a blank last line is an empty piece). The lexer already
consumes the directive and records the filename. In that mode neither map is published. The
TAIL before it can be the default, each measured: (a) eleven fmt helpers still take a bare
`line: u32` and key by line (fmt_static_is_directive, fmt_struct_decorator_lines,
fmt_body_needs_auto_region, fmt_auto_region_number, fmt_block_from_source[_at_indent],
fmt_render_postfix_can, fmt_render_guard_can, fmt_line_is_implicit_submit,
fmt_line_starts_with_catch, fmt_has_try_before) — the 1b pattern again, their callers hold a Pos;
(b) the two `emit_ast_line_end` sites and the probe at elisac.elisa:19240; (c) stage0 uses TWO
offset conventions for synthesized names: `__auto_<n>` is the BUFFER offset (directive bytes
included), but the machine-mode enum `__MachineMode_<hash>_<n>` is FILE-RELATIVE (434 with or
without the leading directive; stage1-with-directives printed 561 = 434 + one directive) — so
the machine-name site must subtract the directive bytes before its file, i.e. keep a per-file
base offset (the line map already knows every file start). With directives on today: fmt 62/77,
iface 122/124 — exactly the sites in (a)-(c). When they are done, the maps retire and test-
runner's 160 skipped include-bearing units become comparable.
MEASURED FURTHER 2026-09-07 02:15 — converting the eleven fmt helpers to offsets (done, byte-
preserving by default: fmt 77, lowered 76, iface 124 with the switch off) moved the switched-on
fmt number NOT AT ALL (62), because the remaining breakage is not range lookup but LINE AS A
GLOBAL ORDER: with directives on, the fmt emitter interleaves top-level declarations (the
`using` rows, consts) by ascending `.line`, and lines restart per included file, so
`cpp_unordered_map` prints `def fail(…)` where stage0 prints `const ARENA_BACKEND_LIBC_MALLOC`;
the header emitter matches annotations by line the same way (`wolf_pointer_memset`: stage0
emitted a header, stage1 none). ROOT CAUSE: `Ast.Annotation` / `EnumAnnotation` /
`LocalRegionAnnotation` carry a `line` and no byte offset, so every consumer that orders or
matches by annotation line breaks the moment lines are not unique. The foundation for the rest
of step 2 is therefore: give the annotation records an `offset: u32` (set at every parser
creation site from the token's `start`), then order/match by offset in fmt and the header
emitter; plus the two `emit_ast_line_end` sites, the probe at elisac.elisa:19240, and the
file-relative convention for `__MachineMode_…_<n>` (a per-file base offset from the line map).
CORRECTED 2026-09-07 (gate gate_ao running on the annotation-offset foundation): the "file-
relative `__MachineMode`" reading was WRONG. stage0's `Pos.Offset` is the buffer position for
every synthesized name; the raw-file offset of the fixture's `machine` is 307, stage0's 434 =
307 + one 127-byte directive, stage1's 561 = two — stage1's emitter added the directive-free
fallback delta (`path+9` in the `__MachineMode_` rewriter; the map delta in
`fmt_auto_region_number`) on top of an offset the lexer had already measured past the spliced
directive. And `fmt_body_needs_auto_region` bails when `emit_fmt_offset_delta(0) < 0` (no map)
— which is exactly the directives-on state, so every auto-region fixture declined: that is the
bulk of fmt 62/77. Fix: `emit_fmt_offset_delta` returns 0 when directives are on (the fallback
is `< 0`-gated, so 0 disables it at both sites). No per-file base offset is needed.
MEASURED 2026-09-07 04:10 with the zero-delta fix seeded: switch ON fmt 77/77 (was 62) and
iface 124/124 (was 122) — the fmt/iface tail is CLOSED with directives on. Header: all 20
FAILED fixtures print the same `L1019: try without else requires the current function to
return an error union` — one cause: `enclosing_try_function_line` took the largest function
`Symbol.line <= try line` (line as a global order; L1019 is in the spliced prelude), and the
`__error_set_family` rows were matched by function line. Fix in flight (batch zh): `Symbol.offset`
(add_symbol threads it; Func + extern-callable sites pass the Decl pos offset), `offset` on the
`__try_without_else` and `__error_set_family` rows, and an offset-first lookup with the old
line lookup as the fallback for producers without offsets. Test-runner: stage1's
`emit_test_runner_report` prepended its own `#line 1` over a buffer that already opened with
stage0's (stage0's emit_runner.go adds none) — now skipped when directives are on.
MEASURED 2026-09-07 04:12 (batch zh4, seeded with all three fixes): switch OFF fmt 77, lowered
76, iface 124, header OK, test-runner OK, diagnostics OK; switch ON fmt 77/77, iface 124/124,
header OK, test-runner OK. Every measured emit mode now matches stage0 with the directives
spliced. Remaining before flipping the default: lowered under the switch (running), a full
gate on the Symbol.offset change, then the flip itself (make `line_directives_enabled` true
by default, delete the ELISA_STAGE1_LINE_MAP / OFFSET_MAP publication and their readers).
DESIGN DECISION 2026-09-07 04:45 — flip WITHOUT line renumbering. What every measured mode
needed from the directives was stage0's BYTE OFFSETS (the directive bytes in the buffer);
the lexer's renumbering (`lexer.line <- N` on `#line N path`) bought nothing measurable and
costs two whole classes: 62 bare-line equality lookups in src/semantic (each a silent wrong
answer once two files share a line number — `function_is_variadic(annotations, line.line)`
is one) and file attribution for 843 diagnostic sites (279 carry no Pos at all): with
renumbered lines and no map, a fault in an included file prints the ROOT path. The lexer's
directive test (`frontend_case_line_directive_retargets_filename`) asserts only the filename
retarget, `-emit tokens` and `-emit ast` print no line numbers, and the two diagnostic
printers already go through the map-aware `push_diagnostic_location`. So: the lexer consumes
the directive as ONE BUFFER LINE (`lexer.line + 1`, filename retarget kept), lines stay
unique across the unit, ELISA_STAGE1_LINE_MAP stays the (already exact) file+line
attribution, ELISA_STAGE1_OFFSET_MAP retires (delta 0 everywhere), and `#line` directives are
spliced unconditionally. Documented divergence: a USER-WRITTEN `#line` is not honoured for
line numbering by stage1 (none exists in src/ or any fixture). Acceptance: full gate with the
switch on, then the flip, then the test-runner smoke drops its include `continue`.
FLIPPED 2026-09-07 05:25 (gate zf3 running): directives are spliced BY DEFAULT
(`ELISA_STAGE1_LINE_DIRECTIVES=0` opts out), the lexer counts a directive as one buffer line
(no renumbering; filename retarget kept), the LINE map is published unconditionally and is
the file+line attribution for every printed location (push_diagnostic_location, and the
new flat_line_to_original for the ABI-lint issue lines), the OFFSET map is no longer
published. Measured on the flipped default: fmt 77, lowered 76, iface 124, header OK,
tokens 281/281, diagnostics 294/294, and test-runner 129 -> 149 byte-identical / 0 divergent
once its include `continue` was dropped — the last 20 needed stage0's rule that `extern
puts(` is declared only when the expanded unit does not already contain it. Follow-up
(cleanup commit, after the gate): retire the offset-map machinery — push_offset_map_entry,
s0_extra / line_directive_length, the ELISA_STAGE1_OFFSET_MAP reader in
emit_fmt_offset_delta, fmt_map_delta_probe and the `< 0` bail in fmt_body_needs_auto_region,
the `__MachineMode_` `path + 9` fallback, the ELISA_STAGE1_DUMP_OFFSET_MAP hook — and the
wrapper-era comments that describe the maps as the mechanism.
FOUND BY THE GATE 2026-09-07 05:38 (cli_includes_smoke §6, plus a hand probe): with the
directive counted as a buffer line, the LINE map's entries were recorded BEFORE the directive
line — every mapped diagnostic line was one too high (`c.elisa:6` for a fault on line 5).
Fixed by pushing the root and resume entries AFTER the directive; and a second one the smoke
does not cover: a DEDUPLICATED include leaves stage0's newline-guard byte as an empty buffer
line that emitted_lines never counted, so every line after it mapped one too low per
dedup'd include (probe: `include b / include c(includes b) / include b` gave a.elisa:7 for
line 5). Now counted. Both shapes are probes only — the second belongs in
cli_includes_smoke §6 as a fixture (TODO with the cleanup commit).
FOUND BY THE GATE 2026-09-07 06:16 (lexer parity, `line_directive.elisa`): the lexer harness
DOES pin stage0's renumbering for a user-written `#line` (token positions hashed against
stage0), so "no renumbering" cannot be the lexer's spec. Split by caller instead:
`Lexer.renumber_on_directive` defaults to true (stage0 semantics — what the harness, the
unit tests and any direct lexer user see), and the driver tokenizes the units IT expanded
through `frontend_tokenize_expanded_unit`, which clears it: there the directives are the
driver's own splices, lines stay unique buffer lines, and the line map attributes. The only
divergence left is a user-written `#line` inside a unit compiled by the driver (counted, not
honoured) — no such source exists. Batch zf6: reseed, lexer parity, dedup probe, full gate.
FOUND BY THE GATE 2026-09-07 06:58 (zf6: 345 ok, exactly 2 FAIL): the buffer-line design's
true cost is the set of LINE-SURFACING sites — numbers that leave the compiler and must be
stage0's: the effect-handler clone symbol `__effect__<src>__<handler>__<LINE>__at_<n>`
(parser_effect_specialization) and the runtime panic location `panic at FILE:LINE:COL`
(emit_panic_report). Both were +1. Mechanism: the driver mirrors every line-map entry into
two Lexer-level tables (`source_line_map_flat/orig`) and `source_original_line(flat)`
translates; the two sites, the ABI-lint issue line and the driver's diagnostic printer all go
through it. Rule for the future: a `Pos.line` that is COMPARED stays a buffer line; a
`Pos.line` that is PRINTED or NAMED goes through source_original_line. Batch zf7 = the fix,
the two smokes, the dedup probe, a fresh gate.
NOTE 2026-09-07 07:40 (found while probing): stage1's own backend DECLINES darray-typed
globals (`source_line_map_push@… (expression statement)`, `source_original_line@… (index
expression)`) although stage0 compiles them — every `global` in src/ is scalar for that reason.
The translator now reads ELISA_STAGE1_LINE_MAP through getenv (declared once, in
src/lexer/lexer.elisa). Also seen: stage1 types `value_bytes + 0` (a `u8&` plus an integer
LITERAL) as i64 and rejects the binding, where stage0 accepts it — a stage1 over-rejection on
`ref + literal`; `ref + i64_variable` is fine. Both belong on the backend gap list.
DONE 2026-09-07 08:29 — §4.2 step 2 landed (commit after 67a15bab): directives on by
default, buffer-line design, full gate green (zf9: 345 ok, rc=0). Left for the cleanup
commit: retire the offset-map machinery (37 sites, inventory in the session log), fold the
driver's two map parsers onto source_original_line, and rewrite the wrapper-era comments.
CLEANUP 2026-09-07 08:45 (batch zc2: seed ok, fmt 77 with auto-region rendering now
unconditional): the offset-map machinery is gone — emit_fmt_offset_delta, push_offset_map_entry,
line_directive_length, the s0_extra/offset_map threading through expand_includes and its
four call sites, the ELISA_STAGE1_DUMP_OFFSET_MAP hook, fmt_map_delta_probe and the `< 0`
bail in fmt_body_needs_auto_region, the `__MachineMode_` `path + 9` fallback (−128/+18 lines);
the wrapper-era prose is rewritten. Gate pending; then commit.
Step 2 as it was planned: emit
stage0's `#line` directives throughout the driver's expansion (the lexer must honour them —
re-attribute line/column/file), after which stage1's flat buffer EQUALS stage0's, every
auto-region offset matches with delta 0, the offset map and the line map both retire, and
test-runner's 160 skipped include-bearing units become comparable. The linear scan is also a
perf item on an 11 MB unit (50 sites x O(tokens)); the binary search fixes it as a side effect.
Mechanics for step 1, measured: `fmt_stmt_line` is a GLOBAL mutable u32 in emit_fmt_expr.elisa
set by the statement emitter — add a sibling `fmt_stmt_pos: Ast::Pos` set at the same
assignments; the six bare-`line` callers in elisac.elisa are decl-level helpers whose `line:
u32` parameter becomes the declaration's Pos (their callers already hold it); no binary-search
helper over tokens exists yet — write one keyed on `tokens[i].start`.
`-emit fmt`/`iface`/`doc`/`header` recover token spans keyed by LINE NUMBER. That is why
`#line` directives regress fmt 32→19 and why test-runner cannot echo stage0's
directive-bearing expansion. Once keyed by token index: test-runner's remaining byte
difference closes, cross-include diagnostic attribution needs no map, and 4.1 gets simpler.
Files: `src/driver/formatter/emit_fmt_expr.elisa` (`fmt_*` span recovery), `elisac.elisa`
`emit_iface_decl` token-span path, `c_header.elisa`. Gate: all four `emit_*_parity` ratchets
must not drop; test-runner 52/52 + build-and-run.

### 4.3 Linking in the driver
MEASURED 2026-09-06 — most of this was already in the driver: `run`/`test`/`bench` (project
subcommands), `-emit test`, and `c-archive` all link inside `elisac.elisa` via `system()`
(`link_executable`, `link_test_runner`), with the weak-symbol callback fallback written to
/tmp and `-link/-L/-l` honoured through ELISA_STAGE1_LINK; `main` already had the `exe`
branch (object beside the executable, link, unlink) and `exe` was already a CLI-door mode.
What was NOT: the wrapper still rewrote `-emit exe` into `obj` + a bash link line of its own;
`link_executable` read only its private `ELISA_STAGE1_RUNTIME_OBJ` (the gate, the wrapper and
the docs say `ELISA_RUNTIME_OBJ`) and hard-coded `clang` from PATH where the wrapper used the
LLVM-matched `ELISA_CLANG`. DONE 2026-09-06 (full gate 345/346 in 21m42s, the one miss the backend_native in-gate flake
above; 511/511 standalone): the wrapper passes `exe` through
with `ELISA_RUNTIME_OBJ` and `ELISA_CLANG` in env and its link block is deleted;
`link_executable` honours both runtime names and `ELISA_CLANG`. Direct probes answer 42 with
either clang and leave no temporary; the 8 `-emit exe` smokes, stage1_product and
project_build (13/13) pass. NOT done, deliberately: the "runtime object next to the binary"
default — link_executable has no argv[0]; the repo-relative default plus the env stands.
`-emit exe`, `run`, `test`, `bench`, `c-archive` shell out to host clang from BASH. Move the
spawn into the driver (`posix_spawn`/`execvp` extern, already used for `c-bind-check`'s `cc`
subprocess — reuse that path), honour `-link/-L/-l` and `-target-triple` (already parsed), and
find the runtime object without `ELISA_RUNTIME_OBJ` being mandatory (default to
`build/runtime/elisacore_runtime.o` next to the binary, error by name when absent). Gate:
`project_build_smoke.sh` (stdout/stderr/rc parity), `stage1_product_smoke.sh` (exit 42).

### 4.4 `-emit wasm` without Python
`wasm_build.py` does: portable runtime object build (content-addressed cache under
`build/wasm-cache`), `wasm-ld` invocation, `.mjs`/`.d.mts`/`.d.ts` facade generation from the
export list, `.json` manifest, component mode (`--wasm-only --component-type`). The facade
generator is a projection of the export table the driver already has (`pymodule` does the
same job for Python in Elisa). Port in this order: manifest → facade → link step → cache.
Oracle: `wasm_smoke.sh` end-to-end (Node loads and runs the module) plus byte-identical
sidecars against the Python output for the whole transition, then delete the Python.

### 4.5 `pymodule-so` build
SCOPED 2026-09-06 — NOT "the same shape as 4.3". The wrapper's pipeline (lines ~500-720 of
`elisac_stage1.sh`) does, in order: validate the python/python-config pair; auto-build the
runtime object when absent; `-emit pymodule` for the manifest; three Python introspections
(the module name from the manifest, `sysconfig.get_config_var("EXT_SUFFIX")`,
`_imp.extension_suffixes()` to decide whether `-o` already carries a suffix); `-emit pymodule-c`
for the shim; `python3-config --includes/--ldflags`; `clang -c -fPIC` the shim and the callback
fallback; `clang -shared` with the runtime object. Moving it into the driver means the driver
spawning Python (system() + a temp file, the way it already shells out to clang) for the
three introspections, or reimplementing EXT_SUFFIX/ldflags discovery — the latter is
platform-specific and exactly what the two-interpreter mismatch guard exists to catch. Gate:
the twelve `pymodule_*_smoke.sh` that end in `-emit pymodule-so` plus `pymodule_python_bin`.
Not started. Same shape as 4.3 only in that: the driver already emits the C and the `.pyi`; the wrapper finds
`python3-config` and links. Move discovery + link into the driver behind `-emit pymodule-so`.

### 4.6 Delete the wrapper
When 4.1–4.5 are green: `elisac_stage1.sh` = seed build + `exec bin/elisac-stage1 "$@"`.
Update every smoke that greps wrapper error strings (a sixth of the suite greps for wording;
expect ~16 red smokes on the first run, as the diagnostic-text change produced).

---

## 5. Phase 3 — the four missing surfaces (weeks 4–12, parallelisable)

### 5.1 Column spans: 148 pending → 0
Mechanical per check: replace the bare `line: u32` parameter with the offending EXPRESSION
and report `Ast::expr_pos(expr)`; `check_affine_collection` and `resolve_types` are the worked
examples. Rules: the STATEMENT's span is wrong (64 diverged that way and were rolled back);
`if xs.count:` reports at `xs.count`. Order: highest-frequency kinds in
`test/fixtures/diagnostics/` first (UndefinedName, TypeMismatch, arity). Also drive the 86
`pos_at_line` parser sites down — each is a synthesized node; give it the span of the token
that caused synthesis. `diagnostic_columns_smoke.sh` prints the count on every run; DIVERGED
fails the gate.

### 5.2 Parse-error wording and recovery
stage0 names the token KIND (`unexpected token DEDENT`), stage1 the TEXT; recovery differs
(3 errors at line 4 vs stage0's 2 at line 3). `parser_ast` replay is 100/100 on
ACCEPTANCE only. Add a parse-error MESSAGE diff over `test/fixtures/parser/*.neg.elisa`
against stage0 (same shape as `diagnostics_diff.sh`), ratchet from wherever it lands, then
port stage0's kind-naming and its error-recovery synchronisation points (statement start,
DEDENT) into `parser_core.elisa`.

### 5.3 `-emit ir` writer — widen the closed subset; then accept `.elisair` as INPUT
Writer: covers plain callable externs + decorators (`ir_writer_smoke.sh`); refuses richer
extern forms because the compact side tables are lossy. Oracle is exact and total:
`elisac -emit lowered <bundle> == elisac -emit lowered <source>`. Grow the node mapping until
the 254-bundle corpus stops refusing; refuse BY NAME wherever stage1's AST cannot pick one
stage0 type (`Expr.Refinement` = `TryExpr` | `GetExpr`) — never guess. Wire kinds: `Position`
and `Params` are inline structs (kind 7); ints zigzag; `IntLit.Value` is a STRING; zero-valued
fields omitted; emit map fields LAST for determinism (encode 20× and compare).
Input: map decoded nodes onto stage1's AST (the 148-distinct-type-names wall is for THIS,
not for reading). Gate: source-vs-bundle `-emit ast` 254/254 and interpreter round-trip.

### 5.4 The fact system → `-emit semantic` / `-emit facts`
The one "needs a subsystem" call that held under re-measurement, twice. ~4,000 lines in
stage0: CFG construction (a plain statement walk), graph partitions / alias equivalence
classes, cleanup plan, return isolation, fact transforms + formatters, the fact-trace filter
language (`contract: version=fact-trace-v2 order=… matchers=… filters=…`). Output is
98,663 lines over 56 fixtures; 234,495 alias facts. The trivial subset reaches 2/56 — do not
rebuild it expecting more. Plan, each step with its own byte-diff gate against stage0:
1. CFG builder over `Ast::Stmt` with stage0's block numbering (verify via `fact_blocks`);
2. `fact_snapshot` (params, returns, alphabetical qualified function order);
3. `fact_exits`, `fact_transforms` (refinement: control-flow guard → non-null);
4. alias classes (`fact_groups`);
5. the filter language and the `=== lowered ===` section for `semantic` (needs 6.2).
Prerequisite: 5.1 (every position is `file:line:col-endcol`). This is the largest single item
in the plan; budget it as a subsystem, not a mode.

### 5.5 `project easm-lint` — the register-liveness closed set
130 agreeing / 782 refused / 0 diverged; boundary is parameters and non-void returns (both
force `inputs:`/`outputs:` and reach register dataflow). 126 issue codes total; 13
implemented atomically (a partial checker cannot skip checks — 3-of-13 gave 808
divergences). Next closed set: parameterised routines. Steps: extend the corpus in
`easm_lint_differential_smoke.sh` FIRST and read the reachable-code count; implement
establish/read/overwrite liveness over the instruction stream (`input-register-unused`,
`return-register-not-written`, `register-read-uninitialized`, `implicit-read-uninitialized`);
then stack alignment (`stackMod`), callee-saved proofs, direction flag, operand-size
inference, frame carriers, lockstep composition — each as its own atomic closed set with a
FAILING fixture per code verified against stage0. Source: `easm.go` (163 functions, 19
analysis passes, ~3.9k lines); stage1 already has `easm_model/parse/verify_*.elisa`.

### 5.6 `-emit serve` + `-addr`
231-line HTTP/1.1 compile server in stage0; dispatches to `semantic`, `facts`, `ir`. Do last;
it needs 5.3–5.4 for parity and it is a network service that compiles submitted source —
owner decision (§8) before a second implementation exists. If built: libc sockets via externs,
a minimal request parser, the JSON encoder from `project.elisa`.

---

## 6. Phase 4 — presentation ratchets and remaining polish

### 6.1 `-emit fmt` 32/56, `doc` 45/56, `progress` 47/56
2026-09-06: `emit_fmt_parity_smoke` went from 62 to **77 byte-identical fixtures** the moment
the wrapper stopped supplying its own offset map (§4.1 flip) and the driver's byte-exact one
was used instead — fifteen fixtures whose only divergence was an `__auto_<offset>` number
displaced by a non-ASCII byte in a comment. Raise the ratchet (32) to 77 once the flip lands.
- fmt: 9 `<fmt-*-todo>` markers (lambda body, `can`, `static`, block, stmt, pattern, decl,
  op). Port each arm; the known ceiling is stage0's `__auto_N` region naming (upstream
  stable-name change needed — §7).
- doc: 11 remaining diffs; re-measure and list them (the four non-obvious rules — canonical
  unparse, auto-region wrap, `static if` chain collapse, field types from tokens — are done).
- progress: the 9 remaining are stage0's structural-list-descent discharge
  (`while (…) and a.end.next != null: a.end <- a.end.next`); stage1 over-warns, which is the
  acceptable direction. Port the descent rule only with a fixture that FAILS when the rule is
  wrong in the under-warning direction.

### 6.2 `-emit lowered` 33/56 — needs the analyser's in-place desugarings
2026-09-06: 76 of 158 byte-identical through the flipped wrapper (ratchet raised 33 -> 76); the
remaining 82 are the analyser desugarings below, not offsets.
The 23 remaining need UFCS → free-call rewriting, overload mangling to `__ovl__`, and
address-of insertion applied to the AST before unparsing. stage1's semantic layer does not
mutate the AST. Options: (a) a separate desugaring pass producing a lowered CLONE of the tree
(the effect clone machinery shows the shape), or (b) an unparser flag that renders those
three transformations on the fly from resolution results. (b) is smaller and cannot corrupt
the tree the backend lowers. Also feeds 5.4's `=== lowered ===` section.

### 6.3 `-emit packed` — the `common:` policy
Blocked on §8 decision. If (b) "match stage0's side table" is chosen: touches
`packed_row_llvm_type`, `packed_row_bytes`, every `+ commons` payload shift, the common
read/write paths, and the AoS prefix-column write path that just got fixed
(`aaf74a57`/`bbb89bcd`) — a subsystem that has segfaulted under change twice. Gate: the
word-index table in the memory note (stage0 1,2 vs stage1 2,3 with a common; both 1,2
without), the packed smokes, and the compiler's own AST store (self-host).

### 6.4 `-emit interpret` — 2 known stage0-interpreter bugs
`generic_default_argument` (generic call binding a named argument by POSITION — stage0 bug,
non-generic half fixed upstream in `8836d1d5`) and `uintptr_corpus_probe`. Fix the generic
half upstream (§7), then drop `EXPECTED_DIVERGENT`.

### 6.5 Symbol parity (`nm` diff) — re-measure at matched -O0
`python3 test/parity/backend_and_llvm/stage0_backend_recorder/be_symbol_diff.py /tmp/be_oracle.tsv` at -O0
BOTH sides (comparing defaults measures the -O3 flag: 269/277 "divergent"). Last 270/3/3.
Remaining by design: `_axpy` (internalization policy), 2 dview helper EXTRAs (different
lowering). Re-run after every export/ABI change (`ab348cb5`, `90028083`, `d552a6fa` all
touched this area since the last measurement).

### 6.6 Performance
Compile-CPU baseline 66.5 s (`compile_cpu_time.py`); driver self-compile 27 s → 17 s after
the 09-01 allocator work (`1ff636ae`: memcpy relocations, 1 MiB regions, free-list hint).
`elisacore_std/arena.elisa` now has `free_list` fields — confirm the block-cache idea from the
arena note is what landed (it was blocked on cross-repo vendoring; if the std was re-vendored
with it, the note's "blocked" is stale). Next measured targets, in order: `sample` the
self-compile again for the top leaf; the semantic field-chain memo (`6278d3f9`,
`6921b84a`) suggests more hash-chain walks exist (`bf2b1319`, `a584ab52`) — profile before
guessing. Keep `compile_cpu.baseline` ratcheted.

### 6.7 Platform portability
- MEASURED 2026-09-06 on Ubuntu 24.04 x86_64 (Vast instance): stage0 needs LLVM >= 19
  (`LLVMDIBuilderInsertDeclareRecordAtEnd`), a `C.ulonglong` cast in `llvm_exprs_fstring.go`
  (uint64_t is `unsigned long` on Linux; patched in both repos), AND `z3` on PATH: the CLI
  defaults `enableSMT: true`, so without a solver every `ensure` on a conditional fails with
  "could not be proven statically" — the std's `max/min/clamp` included. The wrapper's link
  line is macOS-only (`-Wl,-dead_strip`, `-Wl,-stack_size`, `-lLLVM`); a clang shim that maps
  them to `--gc-sections`/`-lLLVM-21` was enough to seed.
- `host_platform_name()` constant `"macos"` — Linux needs `uname` via extern;
- smokes assume Mach-O (`file` says Mach-O, `nm` output shapes, `-dead_strip`); audit
  every `.sh` below `test/parity/` for `Mach-O|otool|-dead_strip` and gate them on host;
- Apple clang vs LLVM clang note in the wrapper (LLVM_CONFIG compatibility);
- WASM: aggregate exports are rejected by design (adapters are the escape hatch) — keep.

---

## 7. Cross-repo items (Elisa-core / stage0)

Held here because the stage1 oracle depends on them. Sequencing constraint: the Elisa-core
git hook rebuilds `~/.elisac/elisac` on every commit — never commit to stage0 while a stage1
gate is running.

7.1 Effectful-helper specialization in stage0 (parity for §3.1).
7.2 Interpreter generic named-arg-by-position bug (§6.4).
7.3 Warnings on STDOUT and non-reproducible warning output on large inputs (noted 08-17,
    never chased): run `-emit obj` on the compiler source 10× and diff stderr/stdout.
7.4 `AssignableTo` through the variable-assignment path with a generic return (`take_result`,
    §3.3.4).
7.5 `__auto_N` region naming stability (fmt ceiling, §6.1).
7.6 stage0 accepts `handler H() for A.Tick:` when uninstalled — decide whether stage0 should
    reject too (the owner's rule is "modules are accessed with `::`, and if the compiler
    allows `.` it should not").
7.7 Vendored runtime: keep `check_runtime_drift.sh` green; every `elisacore_std/*.elisai`
    re-vendor must copy EVERY file (the guard's own advice was wrong once).

---

## 8. Decisions the owner must make (do not guess these)

| # | question | default if silent |
|---|---|---|
| D1 | Adopt stage0's two-message wording for mismatched effect heads (§3.1.3)? | keep stage1's until stage0 has the feature |
| D2 | Port effectful-helper specialization to stage0 (§3.1.7)? | no; stage1-only gate |
| D3 | ~~By-value parameter drop~~ — RESOLVED: already fixed by `1f6db0c0`; no decision needed | — |
| D4 | `common:` layout — RESOLVED 2026-09-05: report is now truthful and matches stage0 field-for-field; the only residue is physical AoS row bytes (24 vs 32). Keep current unless a store must cross compilers. | current |
| D5 | Build `-emit serve` at all (§5.6)? | no |
| D6 | Switch `scripts/build_runtime_object.sh` from stage0 to stage1 (trust-root change)? | no |
| D7 | Delete the wrapper once §4 is green (removes the Python dependency entirely)? | yes, staged |
| D8 | SMT/Z3 stays out of scope? | yes |
| D9 | stage0 rejects `handler for A.Tick` uninstalled (§7.6)? | yes, for consistency |

---

## 9. Sequencing and milestones

```
M0 (day 1)     §2: commit, re-baseline, fix the three stale docs, refresh memory notes
M1 (week 1-2)  §3.1.4-5, §3.3.5, §3.2 investigation, §3.6/3.7 confirmations
M2 (week 2-3)  §3.3.1-3.3.4 permissive gaps (each behind a stage0-measured table)
M3 (week 3-4)  §3.1.1-3.1.3, §3.1.6 stress test, §3.4 over-reporting re-measure
M4 (week 3-6)  §4 driver owns the CLI (4.1 → 4.2 → 4.3 → 4.4 → 4.5 → 4.6)
M5 (week 4-8)  §5.1 columns to 0, §5.2 parse errors, §5.3 ir writer/reader
M6 (week 6-12) §5.4 fact system, §5.5 easm liveness set, then §5.6 if D5=yes
M7 (rolling)   §6 ratchets, §6.5/6.6 re-measures, §7 upstream items as they unblock
```

Exit criterion for "the compiler is finished to declared scope": every row of §1.1 either
reads N/N, or its residue is one of the §1.3 deliberate decisions, or it is a §8 item the
owner answered "no". Nothing else counts.

---

## 10. Per-item verification recipe

For each task above, the job script has the same five parts:

```
PART 0  seed build from the edited tree (stage0 -> stage1), touch $STAGE1
PART 1  the task's probe matrix: every fixture through BOTH compilers; print
        s0(rc,run) s1(rc,run) and the first two lines of each diagnostic; flag DIVERGES
PART 2  the focused smoke(s) named in the task
PART 3  differential_corpus.sh + adversarial_differential.py (-O0 and -O2)
PART 4  self_host_gen2.sh + self_host_gen3_smoke.sh (run ALONE, not in parallel with PART 2/3)
PART 5  ELISA_GATE_PROFILE=full bash test/parity/run_all.sh   (only before a commit)
echo "ALL PARTS DONE"
```

And the traps that have produced a FALSE reading at least once each — check before believing
a number: a gate on `bin/elisac-stage1` tests THE SEED, not the tree; a self-hosted emitter
fix needs TWO generations before it runs; never judge `run_all.sh` from the tail (the SKIP
list prints last); a "DECLINE" in the corpus can be a TIMEOUT; `build/parse_report` is stale
unless rebuilt through the sourced script; `$(find …)` unquoted splits the repo path on its
SPACES; BSD `sed` ignores `\b`; `sview(value, start, END)` takes an END index, not a length;
`git stash` on a clean tree pops an unrelated older entry — use `git worktree`.

- **Ancestor-relative Core identity milestone (2026-09-26, Core `45ea9245`; Stage1 open):** semantic and backend candidate generation now traverse lexical namespaces from nearest to outermost before alias and explicitly written candidates. Full semantic/backend packages pass. The regression resolves `Right::Message` from `Outer::Worker` to `Outer.Right.Message` while a conflicting root enum has a different payload arity. Candidate `/tmp/elisac-core-relative-candidate` SHA-256 `39f32c289646260dab0b40c33c37ed56cf912a2f6261729cc54044425e35abfc` was built before the commit and executes result 42 with verified LLVM at O0/O2; a wrong-owner return rejects without LLVM/object at O0/O2. Fixtures are preserved by `4efda861`. Stage1 still rejects the ancestor-relative qualifier: its semantic expression walker checks only the immediate `table.current_module`; its backend owner matchers also require a coordinated ancestor precedence audit. Full ancestor identity is therefore incomplete.

- **Measured ancestor-relative scalar identity defect (2026-09-26, still open):** `test/repro/enums_and_constants/enum_module_aliases/accepted/enum_module_ancestor_scalar.elisa` gives root `Right.Message.Ready` ordinal 1 and ancestor `Outer.Right.Message.Ready` ordinal 0. Core candidate `39f32c289646260dab0b40c33c37ed56cf912a2f6261729cc54044425e35abfc` emits the ancestor tag 0. Retained Stage1 `ca466bb5` accepts the program but emits `store i32 1` and compares against 1 inside `Outer::Worker.answer`, selecting the root enum. Runtime result 42 would falsely appear correct because construction and comparison share the same wrong row. Close this with declaration-specific tag assertions, coordinated scalar annotation/constructor/pattern ranking, nearest-owner and wrong-owner controls; do not infer scalar correctness from the payload-only candidate. Packed head resolution and hierarchy alias rows retain the same direct-or-immediate-enclosing first-row strategy and require equivalent ranking/representation checks.

- **Independent ancestor scalar value oracle:** `enum_module_ancestor_const_values.elisa` uses `const enum Message of i32` and tests the extracted numeric value against literal zero as well as declaration-relative equality. Core candidate `39f32c289646260dab0b40c33c37ed56cf912a2f6261729cc54044425e35abfc` returns 42 at O0/O2; retained Stage1 `ca466bb5` returns 1 at both levels. Unlike paired constructor/pattern comparisons, the literal-value check cannot pass when both operations choose root tag 1. Preserve the ordinary enum reproducer separately: ordinary enum numeric casts are rejected by Core, and const-enum `is` syntax is not a variant-pattern substitute. Correct scalar annotation identity and head lookup before adding this oracle as a passing acceptance gate.
