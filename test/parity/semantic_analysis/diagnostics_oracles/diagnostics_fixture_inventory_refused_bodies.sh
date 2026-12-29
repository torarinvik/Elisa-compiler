# The fixtures of programs that the checker once let pass and the backend then declined, or
# compiled into something else than they say, appended to the parallel NAMES and EXPECTS arrays
# of diagnostics_fixture_inventory.sh, which sources this file.
NAMES+=(
    control_flow/value_blocks/absent_catch_arm
    declarations/modules/module_in_two_static_branches
    declarations/unknown_methods/method_of_no_type
    functions/calls/no_fitting_overload
    error_handling/catch_and_propagation/raise_alternative_dropped
    control_flow/loop_variables/loop_variable_arguments
    declarations/fields/same_named_structs
    operators/comparisons/enum_without_equality
    operators/comparisons/struct_without_equality
    references/null_arguments/several_nulls
    regions/destroy_statements/destroy_of_a_plain_value
    operators/aggregate_operands/aggregate_operand
    types/referenced_optionals/field_of_referenced_optional
    storage_dependencies/invalidation/storage_dependency_generic_number
    operators/tuple_comparisons/compared_tuples
    collections/constant_texts/text_of_an_array
    types/optionals_and_null/optional_compared_with_value
    collections/dicts_and_sets/dict_index_assign_of_lists
    collections/constant_texts/text_pieces
    types/literals/literals_beside_typed_numbers
    collections/darrays/added_texts
    types/referenced_optionals/looked_up_values
    ownership/value_threading/value_block_changes_by_methods
    regions/region_parameters/growth_through_elements
    regions/region_parameters/pushed_literals
    error_handling/catch_and_propagation/catch_of_a_choice
    operators/comparisons/container_equality
    pattern_matching/match_scrutinees_and_arms/cases_of_unnamed_values
    functions/calls/changes_in_taken_copies
    types/optionals_and_null/optional_beside_value
    functions/calls/argument_count_of_function_values
)
EXPECTS+=(
    'catch expression arms are incompatible: i64 and null'
    'module "Sizes" is already declared'
    'struct "Place" has no field "nonsense"'
    'argument 1 to "least" expects Big, got f64'
    'is a value here and is never raised'
    'argument 2 to "longer" expects sview, got f64'
    'cannot assign to read-only view index result'
    'enum Tree has no == operator, because it is recursive'
    'struct Place has no == operator'
    'refers to overlapping memory'
    '`destroy` takes a region or a value that owns one; "drawing" has type Drawing'
    'operator requires numeric operands'
    'field access requires struct type, got Box&?'
    'view "held" cannot be used'
    'cannot compare (first: i64, second: i64) and (first: i64, second: i64, third: i64)'
    'const "LONG" expects u8[8], got u8[4]'
    'cannot compare Fault? and Fault?: unwrap the optional first'
    'a dict stores a value under a key with `put(key, value)`'
    'f-string interpolation expects a string-like value (sview/dstr/cstr), got bool'
    'argument 1 to "first" expects view[usize], got view[i32]'
    'darray push expects u8, got static u8&'
    'variable "found" expects usize?, got usize&?'
    'value block may not mutate the outer binding "counter" through a call'
    'value in region "<inferred>" is stored into longer-lived region "<region of rows>"'
    'darray push allocates into function-scoped region "brief" while growing "rows"'
    'could not tell which errors the call of this `catch` may raise'
    'compare texts by their views'
    'missing variants: Kind.Array, Kind.View'
    'this change of "total" is lost'
    'variable "own" expects usize, got usize?'
    'function "act" expects 1 arguments, got 0'
)
