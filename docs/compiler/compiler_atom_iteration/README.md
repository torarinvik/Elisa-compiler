# Compiler atom iteration

Run the focused implementation checks with:

```sh
ELISACORE_BIN=/path/to/stage0 python3 test/parity/semantic_analysis/compiler_atom_checks/compiler_atoms_smoke.py
```

Pass atom names to run only selected groups, for example
`python3 test/parity/semantic_analysis/compiler_atom_checks/compiler_atoms_smoke.py backend thread_shareability`.

Every subprocess has a 30-second timeout. The semantic and backend probes each
compiled, linked, and ran in about 1.7 seconds with a warm proof cache on the local
Mac during the 2026-10-21 continuation.

`scripts/development_probes/compiler_atom_slice.py` keeps the current production implementations and
their direct-call closure, all data declarations, overloads with retained names,
protocol/impl members, and the standard runtime. Handwritten probe entry points
exercise region-only specialization, ordinary non-generic rejection, constant
registration/lookup, local shadows, scalar callback-result classification, and
constant-pattern lowering. Indirect function values may require explicit references
in a probe; this tool is a development aid rather than a general linker.

The `pymodule_struct_typedef`, `try_fallback_source`, `authority_coverage`,
`authority_annotation_index`, `iterator_alias_resolution`, `lmut_scope`,
`loop_program_view`, `type_region_suffix`, `holder_view_depth`,
`holder_view_wrappers`, `foreign_handle_flow`, and
`holder_comprehension_alias`, and `try_fallible_entry` atoms use `-strict`.
All other atoms use `-permissive`, so unrelated dependency contracts that
cannot be proved in the sliced context retain their runtime checks. Source
checking and SMT stay enabled in both modes. These results do
**not** qualify a full strict compiler build or establish end-to-end incremental
build time. Keep the complete self-compilation check as a separate gate, also
capped at 30 seconds.

The `scalar_hash_native_smoke.sh` parity check compiles the production `ctx_hash_u64`
and `ctx_unhash_u64` helpers, runs twelve boundary and representative vectors, and
checks the unoptimized hash IR for the expected round operations so an inlined
inverse witness cannot escape the helper-call check. It is discovered by
`test/parity/run_all.sh`, which runs every `*_smoke.sh` below `test/parity/`.

For parser/backend integration (including native execution), run:

```sh
ELISACORE_BIN=/path/to/stage0 python3 test/parity/semantic_analysis/compiler_atom_checks/region_constant_native_smoke.py
```

Set `ELISA_NATIVE_EMITTER_OUT=/absolute/path/to/emitter` to retain the linked
emitter after the temporary test workspace is cleaned up. This option copies the
executable immediately after a successful link; it does not reuse an older emitter.

This builds the current `test/breadth/emit_native.elisa` driver, then compiles,
links, and runs both syntax fixtures. Region-only specialization covers top-level,
module-qualified, and forwarded calls. Integer constants cover returned match
expressions, assigned matches, statement matches, and qualified module constants.
The emitter uses the concrete function's existing hidden-arena ABI for region-only
calls; region names do not become type-template arguments. Return-type resolution
uses the same selected function row as emission. Ordinary non-generic functions
remain ineligible for bracket specialization.

The native integration also checks `scalar_constant_or_match`: the word `or`
retains one OR-pattern (unlike `|`, which the parser expands into arms). Returned,
assigned, and statement matches compare each named or qualified integer constant
and exercise both hits and misses. The shared simple-pattern test resolves pins
through the local scope before constants; a backend atom verifies that a local
shadow emits a slot load rather than folding to the same-named constant. These
checks passed on 2026-10-21 against the current backend source. The atom-slicer
reference regression can run without a compiler using
`python3 test/parity/semantic_analysis/compiler_atom_checks/compiler_atom_slice_smoke.py`.

`scalar_pin_width_match` checks that pinned locals are loaded at their declared
width before they are compared. Native cases cover unsigned extension, signed
extension, a pin wider than the scrutinee, and pinned OR alternatives; the integration
script also checks the corresponding LLVM conversions. Strict stage0 checking and
current-source native execution passed on 2026-10-21.

`region_only_generic_name_collision` checks that a generic in an unrelated module
does not hide a concrete region-only function. It also exercises calls inside a
module and explicit calls to the generic. `qualified_generic_return_width` checks
module-qualified explicit generic calls directly in comparisons, including multiple
type arguments and same-named templates with different return widths. Type inference
now selects the same template slot as emission. Both fixtures passed strict stage0
checking and current-source native execution on 2026-10-21.

`generic_return_declaring_module` covers generic signatures whose unqualified
record names must resolve in the template's module. Its declaring and calling
modules define same-named records with different layouts; the larger result uses
the aggregate return ABI and is passed back into another generic. Return inference,
signature creation, parameter resolution, and arena queries now use the declaration
owner and restore caller scope. The backend atom checks owner restoration, and the
native fixture passed on 2026-10-21.

The focused runner also includes `thread_shareability`: a forbidden callback result
produces `ThreadResultNotShareable`, and the probe reads that diagnostic after the
checker's scratch region is released. This checks diagnostic ownership without
qualifying the complete semantic checker. All four atom groups passed with the
2026-10-21 summary-fixes bootstrap, but full-checker lifetime diagnostics have varied
between runs and remain unresolved.

The `exclusivity` atom invokes the real call-argument checker with two mutable
references to the same place. It verifies `CallArgumentAlias` and the retained
place, callee, and parameter names after scratch release. It passed with the
enum/trace bootstrap on 2026-10-21.

The original two integration fixtures passed on 2026-10-21 with every subprocess capped at
30 seconds. The semantic and backend atom checks also passed (2.06s and 1.59s).
The integration emitter omits the semantic pass, so use both scripts together.
The installed stage1 executable has not been refreshed by these checks: the full
strict bootstrap remains a separate gate and has previously exceeded the 30-second
limit. No full self-compilation or sub-10-second incremental-build result is claimed.

## Parts

The rest of this document is split into these parts, in their original order:

- [Bootstrap profiling under the 30-second cap](bootstrap_profiling.md): Bounded profiling of the sibling Go bootstrap and what still hits the 30-second cap.
- [Store-summary correctness continuation](store_summary_correctness.md): The store-summary correctness continuation: Core regressions, caller contract enforcement, complete native checker runs and their timing investigations.
- [Continuation checks (2026-10-21 and 2026-10-22)](continuation_checks.md): Later continuation checks from 2026-10-21 and 2026-10-22.
