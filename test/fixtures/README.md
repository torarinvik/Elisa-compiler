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
| [`amm/`](amm/) | Automatic memory placement: each program once picked storage that died before its value. | `test/parity/regions_and_memory/automatic_memory/amm_placement_soundness_smoke.sh` |
| [`backend/`](backend/) | Code generation: error unions, foreign (C) interfaces, tuple and enum returns, declines. | backend smokes in `test/parity/backend_and_llvm/` |
| [`copied_values_escape/`](copied_values_escape/) | Values that only copy what they read from local storage, beside addresses of that storage: only the former may leave the function. | `test/parity/regions_and_memory/escapes_and_growth/copied_values_escape_smoke.sh` |
| [`call_result_region_facts/`](call_result_region_facts/) | Calls that hand back a view of an argument whose region ends, and views given for text. Each `.expected` file is Stage0's output. | `test/parity/regions_and_memory/view_lifetimes/call_result_region_smoke.sh` |
| [`counted_prefix/`](counted_prefix/) | LLVM IR functions for the counted-prefix initializer pass. | `test/llvm/memory/prefix_fills/` |
| [`diagnostics/`](diagnostics/) | One folder per compiler area of semantic diagnostics; see [its README](diagnostics/README.md). | `test/parity/semantic_analysis/diagnostics_oracles/diagnostics_smoke.sh` and others |
| [`easm/`](easm/) | Elisa assembly: lockstep equivalence, memory and register checks, frames and guards. | the `easm_*_smoke.sh` checks in `test/parity/elisa_assembly/` |
| [`edir/`](edir/) | Programs lowered to the EDIR intermediate form, including host effects. | `test/parity/driver_and_tooling/intermediate_formats_and_projects/emit_edir_smoke.sh`, `emit_edir_host_effect_smoke.sh` |
| [`effects/`](effects/) | Effect handlers, operations, permissions and effectful helpers. | `test/parity/effects_and_concurrency/effects/effect_handler_stage1_smoke.sh` and `test/proofs/check_effect_*.py` |
| [`emit_reports/`](emit_reports/README.md) | Programs for the compiler's text reports (`-emit doc`, `fmt`, `iface` and others) and the output each report must print. | `test/parity/driver_and_tooling/emit_parity/emit_report_expected_smoke.sh` and other checks in that folder |
| [`extend_escape/`](extend_escape/) | `dst.extend(make())` calls, and views stored inside what a caller passed, that must not let storage escape. | `test/parity/regions_and_memory/escapes_and_growth/extend_escape_smoke.sh` |
| [`function_value_tags/`](function_value_tags/) | Plain functions, C functions and a capturing lambda passed as values, which a mark in the value tells apart, C functions placed at odd addresses, functions of the C library, functions that C functions return, and two files with lambdas that are compiled separately. | `test/parity/backend_and_llvm/export_abi/function_value_alignment_smoke.sh`, `extern_function_values_smoke.sh`, `separate_lambda_objects_smoke.sh`, `test/parity/webassembly_and_gpu/webassembly/wasm32_function_values_smoke.sh` and `extern_function_results_smoke.sh` |
| [`kept_storage/`](kept_storage/) | Views of a function's own storage stored where its caller finds them, as whole values, through a call it lends a list to or behind a reference that a value holds; and what may be stored there. | `test/parity/regions_and_memory/escapes_and_growth/kept_storage_smoke.sh` |
| [`labelled_receiver_calls/`](labelled_receiver_calls/) | Calls through a receiver whose arguments are given by label, in any order and with defaults left out. | `test/parity/backend_and_llvm/values_and_layout/labelled_receiver_calls_smoke.sh` |
| [`lexer/`](lexer/) | Token model and lexer parity inputs. | `test/parity/lexer_and_parser/lexer/run_parity.sh`, `emit_tokens_parity_smoke.sh` |
| [`loops_and_comprehensions/`](loops_and_comprehensions/) | Loops, loop values, early exits, captured loops and comprehensions. | see below |
| [`named_variant_patterns/`](named_variant_patterns/) | `Enum.Variant(field: p, _)` patterns compared with Stage0. | `test/parity/control_flow_and_patterns/pattern_matching/named_variant_pattern_smoke.sh` |
| [`ownership/`](ownership/) | Borrow exclusivity, value threading, `lmut` fields and aliasing of references. | see below |
| [`protocol_functions/`](protocol_functions/) | Functions of a protocol without `self`, called on a type parameter and on the type that implements them. | `test/parity/ownership_and_borrowing/protocols/protocol_functions_smoke.sh` |
| [`referenced_text_views/`](referenced_text_views/) | Views of text a record only refers to, beside views of arrays it owns: growing the record ends only the latter. | `test/parity/regions_and_memory/view_lifetimes/referenced_text_views_smoke.sh` |
| [`region_uninferable/`](region_uninferable/) | Calls whose region parameter cannot be inferred. | `test/parity/regions_and_memory/region_inference/region_param_uninferable_smoke.sh` |
| [`same_named_calls/`](same_named_calls/) | Bare calls to a function whose name another module shares: which of the two decides whether arena values stay readable. | `test/parity/regions_and_memory/view_lifetimes/same_named_calls_smoke.sh` |
| [`self_parse_syntax/`](self_parse_syntax/) | Syntax the compiler's own sources use: regions, constants, generic returns. | `test/parity/semantic_analysis/compiler_atom_checks/stage1_region_constant_smoke.py` and others |
| [`semantic/`](semantic/) | Escape and use-after-free probes (`adversarial_escape/`), callee field growth (`callee_field_growth/`), and arrays grown through calls that name their function by module, alias, labels or type arguments, or stand inside a larger expression (`calls_that_grow_storage/`). | `test/parity/driver_and_tooling/whole_program_oracles/adversarial_escape_smoke.sh`, `callee_field_growth_smoke.sh`, `test/parity/regions_and_memory/view_lifetimes/calls_that_grow_storage_smoke.sh` |
| [`state_machines/`](state_machines/) | Typed-state arrows (`machine_from/`) and machine transitions (`machine_transition/`). | the `machine_*_smoke.sh` checks in `test/parity/control_flow_and_patterns/state_machines/` |
| [`struct_copy_base/`](struct_copy_base/) | Copy-update struct literals `T{..base, field: value}`. | `test/parity/control_flow_and_patterns/blocks_and_bindings/struct_copy_base_smoke.sh` |
| [`unsafe/`](unsafe/) | Input for the `-emit unsafe` capability report. | `test/parity/driver_and_tooling/emit_parity/emit_report_expected_smoke.sh` |
| [`wasm/`](wasm/) | WebAssembly components: each `.elisa` program with its `.wit` interface. | the `wasm_component_*_smoke.sh` checks in `test/parity/webassembly_and_gpu/webassembly/` |

### Inside the grouped folders

| Folder | What its fixtures cover |
| --- | --- |
| `backend/error_unions/` | Catching, returning and forwarding error unions. |
| `backend/foreign_interface/` | Extern functions: fallible `ensure` clauses, views, private externs and C variadics. |
| `backend/c_symbols/` | Functions of a unit that go by names of C functions, beside externs and in a library for a C program (`test/parity/backend_and_llvm/extern_abi/c_symbol_names_smoke.sh`). |
| `backend/tuple_and_enum_returns/` | Functions that return nested tuples, enums and machine states. |
| `backend/decline_line/`, `dict_ref_param/`, `opaque_extern_field/`, `overload_ref_exact/` | One backend smoke each, named like the folder (`test/parity/backend_and_llvm/declines_and_verification/decline_line_smoke.sh`, ...). |
| `backend/struct_operators/` | Operators on structs as method calls: with literals and integers beside them, operands from every place that holds a struct, and results stored through references (`test/parity/generics/struct_operator_smoke.sh`). |
| `backend/enum_darray_payload/`, `backend/lambda_body_source/` | Programs that `test/parity/backend_and_llvm/native_backend_cases/backend_smoke_behavior.sh` compiles and runs. |
| `easm/lockstep_equivalence/` | Two programs run side by side that must (or must not) compute the same result. |
| `easm/memory_and_register_checks/` | Memory direction, address registers and pointer provenance. |
| `easm/frames_preservation_and_guards/` | Stack frames, preserved registers and guest overlay guards. |
| `effects/abstract_operations/` | Abstract effect operations and which operation a call names. |
| `effects/effectful_helpers/` | Helper functions that perform an effect for their caller. |
| `effects/generic_helper_calls/` | Generic helpers that select a handler per instantiation. |
| `effects/handler_declarations/` | Handler signatures, captures, specialization and missing operations. |
| `effects/handler_targets_and_modules/` | Which effect a handler targets across modules and aliases. |
| `effects/helper_calls/` | Calls to effectful helpers: chains, captures, recursion and error unions. |
| `effects/helper_names/` | Effectful helpers that share their name with other functions. |
| `effects/nested_handlers_and_resume/` | Nested handlers, forwarding and `resume`. |
| `effects/permissions_and_global_authority/` | Permission rows, aliases and global authority. |
| `effects/resumable/` | Handlers that suspend, resume and cancel the rest of a computation, and the C host that runs them on WebAssembly. |
| `effects/static_handlers/` | Handlers chosen at compile time. |
| `effects/via_grants/` | `via` grants that let a handler run with a permission. |
| `effects/negative/`, `effects/pending/` | A rejected handler specialization, and a generic handler selection that is not supported yet. |
| `loops_and_comprehensions/comprehensions/` | Comprehension forms and folds (`test/parity/control_flow_and_patterns/loops_and_comprehensions/comprehension_forms_smoke.sh`). |
| `loops_and_comprehensions/early_exit_pairs/` | `break`/`continue` from value blocks, paired with the statement form. |
| `loops_and_comprehensions/loop_captures/` | Loops with captured state, read by `named_variant_pattern_smoke.sh`. |
| `loops_and_comprehensions/loop_value_pairs/` | Loop values bound to a local, paired with the mutable-accumulator form. |
| `ownership/borrow_exclusivity/` | Audit probes for two borrows of one place, in four topic folders. |
| `ownership/lmut_field/` | `place.field <- f(place.field)` with an `lmut` parameter. |
| `ownership/never_leak/` | The `-Wnever-leak` lint, its expected reports, and a program to which each suggested rewrite is applied. |
| `ownership/value_threading/` | The value-threading lint and its expected report. |
| `ownership/value_threading_pairs/` | `x <- f(x)` and the `mutable T&` form, which must compile alike. |
| `semantic/adversarial_escape/` | One escape or use-after-free per file, in topic folders; `.neg` must be rejected. |
| `semantic/literal_width/` | Integer literals that fit and do not fit a sized integer (`test/parity/semantic_analysis/branch_checks/literal_width_smoke.sh`). |
| `wasm/literal_width/` | Integer literals that fit and do not fit the 32-bit `int` and `usize` of wasm32 (`test/parity/webassembly_and_gpu/webassembly/wasm32_literal_width_smoke.sh`). |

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
| `diagnostic_line_parity.baseline` | `test/parity/semantic_analysis/diagnostics_oracles/diagnostic_line_parity.sh` |
| `differential_corpus.oracle.tsv` | `test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh` |
| `parse_error_messages.baseline` | `test/parity/lexer_and_parser/syntax_parity/parse_error_message_diff.sh` |
| `semantic_internal.baseline`, `semantic_internal_oracle.tsv.gz` | `test/parity/semantic_analysis/diagnostics_oracles/semantic_internal_diff.sh` |
