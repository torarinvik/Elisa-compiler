# Diagnostic fixtures

A diagnostic is a message the compiler's semantic checker prints about a program: an error
(the program is rejected) or a warning. Each fixture here is a small, standalone program
that exercises one diagnostic.

## Naming

For a diagnostic named `NAME`:

- `NAME.pos.elisa` must produce the diagnostic.
- `NAME.neg.elisa` is a similar program that must stay silent for it, which guards against
  false positives.
- `NAME.elisa` (no `.pos`/`.neg`) is read by one dedicated smoke, which says what it expects.

Twins always sit in the same folder. File names are unique across all folders, so a name
from a log or an older note still finds its file.

A fixture that Stage0 judges wrongly says so in its first line, for example
`# acceptance: stage1 refuses -- Stage0 misses that ...`. The driver acceptance check holds both
compilers to it.

## Layout

The first level is a compiler area, the second a topic inside it. Each area folder also holds
`diagnostic_counts.baseline.tsv` (see below).

| Area | Topics |
| --- | --- |
| `collections/` | `array_literals/`, `containers/` (scalar mismatches, membership), `darrays/` (builtins, receivers, shapes), `darray_reference_arguments/`, `dicts_and_sets/`, `runtime_key_types/` (which types may be dict keys or set elements) |
| `control_flow/` | `conditions/`, `loops/` (loop variables, ranges, exits), `loop_variables/` (their types in the calls inside a loop), `loop_values_and_function_tails/` (values a loop, value block or function tail yields), `value_blocks/` |
| `declarations/` | `constants_and_constructors/`, `destructured_names/` (`low, high = ...` beside names of an outer block), `duplicates_and_shadowing/`, `fields/` (field access and assignment), `modules/` (modules declared twice), `unknown_methods/` (a method that no function, conversion or builtin gives), `unknown_names/`, `unresolved_names/` (`print` without the std, a qualified type that names nothing, a module alias's type outside its module, an unknown type in a value block) |
| `error_handling/` | `catch_and_propagation/`, `empty_error_sets/`, `error_set_returns/` (the error-set suffix in return-type messages) |
| `escape_analysis/` | `aggregate_reference_escapes/`, `aggregate_reference_returns/`, `local_reference_escapes/`, `unnamed_arrays/` (fixed-size arrays that no name holds), `view_escapes/`: references and views that would outlive their storage |
| `functions/` | `calls/`, `qualified_calls/` (calls through a module path or alias), `contracts/` (`requires`, `ensures`, `decreases`), `effect_permissions/` (`can[...]` rows), `redundant_effect_grants/` (a `can` grant whose effects a surrounding `can` block already grants), `exports_and_annotations/` |
| `operators/` | `aggregate_operands/` (structs and enums, which are no numbers), `arithmetic_and_shifts/`, `comparisons/`, `indexing_and_slicing/`, `redundant_and_constant_logic/` (lints such as self-comparison or a constant condition) |
| `ownership/` | `affine_moves/`, `affine_moves_and_scopes/` (a branch a literal condition never runs, a local declared deep in a loop body, a match over part of an affine local), `affine_moves_in_control_flow/`, `affine_copies_and_borrows/`, `affine_containers/`, `linear_handles/`, `mutation_while_iterating/`, `task_submission/`, `thread_shareability/`, `value_threading/` (`lmut` and `<-` rebinding) |
| `pattern_matching/` | `match_scrutinees_and_arms/`, `patterns/` (bindings, guards, struct and tuple patterns), `when_tables/` |
| `references/` | `null_arguments/` (`null` for several reference parameters), `reference_arguments_and_values/`, `reference_authority_and_writes/` (read-only references and forged ones), `reference_capabilities/` (which references may write), `static_string_bindings/` |
| `regions/` | `destroy_statements/` (values that own no region), `freed_storage_in_values/` (a view read out of a struct or tuple after its arena was freed), `growth_inside_regions/`, `region_blocks_and_qualifiers/`, `region_parameter_container_returns/`, `region_parameters/`, `region_return_escapes/`, `region_store_escapes/` (values moved out of a region block, arrays of this function stored in the caller's struct) |
| `storage_dependencies/` | `invalidation/` (references read after their storage grew or was replaced), `owned_returns/` (results that own their storage) |
| `syntax/` | Forms the parser refuses: inline bodies, stray commas, removed spellings |
| `types/` | `casts/`, `generic_argument_counts/` (how many generic or type arguments a struct takes), `literals/`, `named_and_structural_types/`, `optional_enum_payloads/`, `optionals_and_null/`, `referenced_optionals/` (references to an optional itself), `string_spellings/`, `strings/`, `tuples/` |
| `typestate/` | Typestate and derived-state checks |
| `values/` | `unused_values/` (discarded results), `void_values/` (a `void` used as a value) |

## Who reads these fixtures

- `test/parity/semantic_analysis/diagnostics_oracles/diagnostics_smoke.sh` checks each `.pos`/`.neg` twin for its expected message.
  Its list of names, `test/parity/semantic_analysis/diagnostics_oracles/diagnostics_fixture_inventory.sh`
  together with `diagnostics_fixture_inventory_effects.sh`,
  `diagnostics_fixture_inventory_growth.sh` and
  `diagnostics_fixture_inventory_refused_bodies.sh`, gives each name with its
  folder (for example `operators/comparisons/self_comparison`), and
  `diagnostics_owner_region_cases.sh` and `diagnostics_affine_storage_cases.sh` name their
  files the same way.
- `test/parity/semantic_analysis/diagnostics_oracles/diagnostics_diff.sh`, `diagnostic_line_parity.sh`, `diagnostic_columns_smoke.sh`
  and `driver_acceptance_smoke.sh` compare Stage1 with Stage0 on every fixture below this
  folder; `test/breadth/malformed_input_fuzz.py` mutates them.
- Other smokes in `test/parity/` and proofs in `test/proofs/` name single fixtures by path.

## Diagnostic count baselines

`test/breadth/run.sh --folder-baselines DIR...` counts the diagnostics Stage1 reports for every
fixture below each `DIR` and compares the counts with `DIR/diagnostic_counts.baseline.tsv`.
`test/parity/run_all.sh` passes every area folder. A fixture that is added, removed or whose
count changes fails the check until its area's table is updated. To record the current
counts after an intended change, run:

```sh
test/breadth/run.sh --write-folder-baselines test/fixtures/diagnostics/*/
```

and review the difference before committing it.

## Adding a fixture

Pick the area and topic that match the check under `src/semantic/` that raises the
diagnostic, keep the `.pos` and `.neg` twins together, add the name with its folder to
`test/parity/semantic_analysis/diagnostics_oracles/diagnostics_fixture_inventory.sh` (or, for an
effect-permission fixture, to `diagnostics_fixture_inventory_effects.sh` beside it, and for a
container-growth fixture to `diagnostics_fixture_inventory_growth.sh`, and for a body that no
code can be made for to `diagnostics_fixture_inventory_refused_bodies.sh`), and record its count
in the area's table. When a topic folder reaches 20 files, split it by topic.
