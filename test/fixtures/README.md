# Test fixtures

A fixture is a small input that a test feeds to the compiler: usually an Elisa program,
sometimes an assembly file (`.easm`), a WebAssembly interface (`.wit`), LLVM IR (`.ll`) or a
C file. The fixtures here are not tests by themselves. The scripts in
[`test/parity/`](../parity/), [`test/proofs/`](../proofs/), [`test/breadth/`](../breadth/)
and [`test/llvm/`](../llvm/) compile them and check the result, and each folder below names
the script that reads it.

Two spellings recur in file names:

- `NAME.pos.elisa` and `NAME.neg.elisa` are twins. In [`diagnostics/`](diagnostics/) the
  `.pos` file must raise a diagnostic and the `.neg` file must stay silent. Elsewhere `.neg`
  marks a program the compiler must reject and `.pos` its accepted twin.
- `*_pairs` folders hold two spellings of one program (for example `NAME_value.elisa` and
  `NAME_ref.elisa`) that must compile to the same machine code.

Each folder holds at most 20 files and 20 subfolders, grouped by the language feature or
compiler area its fixtures exercise.

## Folders

| Folder | What its fixtures cover | Read by |
| --- | --- | --- |
| [`amm/`](amm/) | Automatic memory placement: each program once picked storage that died before its value. | `test/parity/amm_placement_soundness_smoke.sh` |
| [`ast/`](ast/) | Small programs whose AST, interface, header and other `-emit` reports must match Stage0. | the `test/parity/emit_*_parity_smoke.sh` checks |
| [`backend/`](backend/) | Code generation: error unions, foreign (C) interfaces, tuple and enum returns, declines. | backend smokes in `test/parity/` |
| [`counted_prefix/`](counted_prefix/) | LLVM IR functions for the counted-prefix initializer pass. | `test/llvm/memory/prefix_fills/` |
| [`diagnostics/`](diagnostics/) | One folder per compiler area of semantic diagnostics; see [its README](diagnostics/README.md). | `test/parity/diagnostics_smoke.sh` and others |
| [`easm/`](easm/) | Elisa assembly: lockstep equivalence, memory and register checks, frames and guards. | the `test/parity/easm_*_smoke.sh` checks |
| [`edir/`](edir/) | Programs lowered to the EDIR intermediate form, including host effects. | `test/parity/emit_edir_smoke.sh`, `emit_edir_host_effect_smoke.sh` |
| [`effects/`](effects/) | Effect handlers, operations, permissions and effectful helpers. | `test/parity/effect_handler_stage1_smoke.sh` and `test/proofs/check_effect_*.py` |
| [`extend_escape/`](extend_escape/) | `dst.extend(make())` calls that must not let storage escape. | `test/parity/extend_escape_smoke.sh` |
| [`lexer/`](lexer/) | Token model and lexer parity inputs. | `test/parity/run_parity.sh`, `emit_tokens_parity_smoke.sh` |
| [`loops_and_comprehensions/`](loops_and_comprehensions/) | Loops, loop values, early exits, captured loops and comprehensions. | see below |
| [`named_variant_patterns/`](named_variant_patterns/) | `Enum.Variant(field: p, _)` patterns compared with Stage0. | `test/parity/named_variant_pattern_smoke.sh` |
| [`ownership/`](ownership/) | Borrow exclusivity, value threading, `lmut` fields and aliasing of references. | see below |
| [`region_uninferable/`](region_uninferable/) | Calls whose region parameter cannot be inferred. | `test/parity/region_param_uninferable_smoke.sh` |
| [`self_parse_syntax/`](self_parse_syntax/) | Syntax the compiler's own sources use: regions, constants, generic returns. | `test/parity/stage1_region_constant_smoke.py` and others |
| [`semantic/`](semantic/) | Escape and use-after-free probes (`adversarial_escape/`) and callee field growth (`callee_field_growth/`). | `test/parity/adversarial_escape_smoke.sh`, `callee_field_growth_smoke.sh` |
| [`state_machines/`](state_machines/) | Typed-state arrows (`machine_from/`) and machine transitions (`machine_transition/`). | `test/parity/machine_*_smoke.sh` |
| [`struct_copy_base/`](struct_copy_base/) | Copy-update struct literals `T{..base, field: value}`. | `test/parity/struct_copy_base_smoke.sh` |
| [`unsafe/`](unsafe/) | Input for the `-emit unsafe` capability report. | `test/parity/emit_unsafe_parity_smoke.sh` |
| [`wasm/`](wasm/) | WebAssembly components: each `.elisa` program with its `.wit` interface. | `test/parity/wasm_component_*_smoke.sh` |

### Inside the grouped folders

| Folder | What its fixtures cover |
| --- | --- |
| `backend/error_unions/` | Catching, returning and forwarding error unions. |
| `backend/foreign_interface/` | Extern functions: fallible `ensure` clauses, views, private externs and C variadics. |
| `backend/tuple_and_enum_returns/` | Functions that return nested tuples, enums and machine states. |
| `backend/decline_line/`, `dict_ref_param/`, `opaque_extern_field/`, `overload_ref_exact/` | One backend smoke each, named like the folder (`test/parity/decline_line_smoke.sh`, ...). |
| `backend/enum_darray_payload/`, `backend/lambda_body_source/` | Programs that `test/parity/backend_smoke_behavior.sh` compiles and runs. |
| `easm/lockstep_equivalence/` | Two programs run side by side that must (or must not) compute the same result. |
| `easm/memory_and_register_checks/` | Memory direction, address registers and pointer provenance. |
| `easm/frames_preservation_and_guards/` | Stack frames, preserved registers and guest overlay guards. |
| `effects/abstract_operations/` | Abstract effect operations and which operation a call names. |
| `effects/effectful_helpers/` | Helper functions that perform an effect for their caller. |
| `effects/generic_helper_calls/` | Generic helpers that select a handler per instantiation. |
| `effects/handler_declarations/` | Handler signatures, captures, specialization and missing operations. |
| `effects/handler_targets_and_modules/` | Which effect a handler targets across modules and aliases. |
| `effects/helper_calls/` | Calls to effectful helpers: chains, captures, recursion and error unions. |
| `effects/nested_handlers_and_resume/` | Nested handlers, forwarding and `resume`. |
| `effects/permissions_and_global_authority/` | Permission rows, aliases and global authority. |
| `effects/static_handlers/` | Handlers chosen at compile time. |
| `effects/via_grants/` | `via` grants that let a handler run with a permission. |
| `effects/negative/`, `effects/pending/` | A rejected handler specialization, and a generic handler selection that is not supported yet. |
| `loops_and_comprehensions/comprehensions/` | Comprehension forms and folds (`test/parity/comprehension_forms_smoke.sh`). |
| `loops_and_comprehensions/early_exit_pairs/` | `break`/`continue` from value blocks, paired with the statement form. |
| `loops_and_comprehensions/loop_captures/` | Loops with captured state, read by `named_variant_pattern_smoke.sh`. |
| `loops_and_comprehensions/loop_value_pairs/` | Loop values bound to a local, paired with the mutable-accumulator form. |
| `ownership/borrow_exclusivity/` | Audit probes for two borrows of one place, in four topic folders. |
| `ownership/lmut_field/` | `place.field <- f(place.field)` with an `lmut` parameter. |
| `ownership/never_leak/` | The `-Wnever-leak` lint and its expected reports. |
| `ownership/value_threading/` | The value-threading lint and its expected report. |
| `ownership/value_threading_pairs/` | `x <- f(x)` and the `mutable T&` form, which must compile alike. |
| `semantic/adversarial_escape/` | One escape or use-after-free per file, in topic folders; `.neg` must be rejected. |

The loose `.elisa` files in `loops_and_comprehensions/` and `ownership/` belong to one smoke
each (`captured_loop_stack_smoke.sh`, `fold_parallel_execution_smoke.sh`,
`fn_field_alias_scope_smoke.sh`, `mutable_ref_scope_smoke.sh`).

## Files at the top

These are recorded expectations that a script compares against, so their paths are part of
that script:

| File | Read by |
| --- | --- |
| `compile_cpu.baseline`, `compile_cpu_reference.c` | `test/breadth/compile_cpu_time.py` |
| `covered_array_nested_iterations.ll`, `guarded_divisor_version.ll` | `test/llvm/loops/` |
| `diagnostic_line_parity.baseline` | `test/parity/diagnostic_line_parity.sh` |
| `differential_corpus.baseline` | `test/parity/differential_corpus.sh` |
| `parse_error_messages.baseline` | `test/parity/parse_error_message_diff.sh` |
| `semantic_internal.baseline`, `semantic_internal_oracle.tsv.gz` | `test/parity/semantic_internal_diff.sh` |
| `driver_acceptance_*.baseline`, `emit_*.baseline` | no script reads these any more |
