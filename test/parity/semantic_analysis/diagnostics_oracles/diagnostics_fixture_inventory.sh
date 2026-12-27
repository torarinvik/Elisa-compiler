# Parallel indexed arrays (name -> exact diagnostic substring expected on the .pos
# fixture and forbidden on the .neg fixture). Each name starts with the topic folder below
# test/fixtures/diagnostics that holds its two fixtures. Deliberately NOT an associative array:
# macOS ships bash 3.2, which predates `declare -A`, and this harness must run under
# the system /bin/bash like every other test/parity script.
NAMES=(
    types/literals/literal_comparison_impossible
    types/named_and_structural_types/named_type_mismatch
    types/casts/invalid_bool_cast
    types/casts/redundant_cast
    declarations/fields/field_immutable_assign
    declarations/fields/field_immutable_assign_indexed
    values/void_values/void_condition
    operators/comparisons/ordering_non_numeric
    collections/darrays/darray_element_mismatch
    pattern_matching/patterns/struct_pattern_type_mismatch
    pattern_matching/match_scrutinees_and_arms/match_arm_enum_mismatch
    functions/contracts/contract_not_first
    functions/contracts/contract_ensure_result_void
    ownership/affine_containers/dict_key_affine
    ownership/affine_containers/set_element_affine
    functions/contracts/unused_decreases
    functions/contracts/ghost_field_default
    declarations/constants_and_constructors/const_enum_storage
    declarations/constants_and_constructors/const_enum_value
    declarations/constants_and_constructors/const_enum_from_value
    declarations/constants_and_constructors/const_enum_literal_argument
    declarations/constants_and_constructors/const_enum_primitive_argument
    declarations/constants_and_constructors/const_enum_primitive_initializer
    declarations/duplicates_and_shadowing/extern_native_symbol_conflict
    error_handling/error_set_returns/raise_without_error_set
    regions/region_parameters/region_annotation_scalar
    regions/region_parameters/region_param_inference_failure
    regions/region_parameters/region_param_ref_field_growth
    collections/darrays/fresh_shape_return_mismatch
    collections/darrays/fresh_shape_argument_mismatch
    regions/region_blocks_and_qualifiers/destroyed_region_use
    regions/region_blocks_and_qualifiers/destroyed_region_allocate
    regions/region_blocks_and_qualifiers/region_shadow_program_region
    storage_dependencies/invalidation/storage_dependency_invalidated
    storage_dependencies/invalidation/storage_dependency_callee_growth
    storage_dependencies/invalidation/storage_dependency_loop_back_edge
    storage_dependencies/invalidation/storage_dependency_write_through
    storage_dependencies/invalidation/storage_dependency_ternary_condition
    storage_dependencies/invalidation/storage_dependency_loop_held_view
    storage_dependencies/owned_returns/storage_dependency_owned_return
    control_flow/loops/loop_literal_array_binder_arg
    ownership/task_submission/submit_unnamed_view_growth
    ownership/task_submission/submit_local_mutable_ref
    ownership/thread_shareability/thread_shareability_ref_call
    ownership/thread_shareability/thread_shareability_branch_shadow
    ownership/thread_shareability/thread_shareability_loop_shadow
    ownership/thread_shareability/thread_shareability_ref_elements
    ownership/thread_shareability/thread_shareability_same_line
    ownership/thread_shareability/thread_shareability_nested_submit
    ownership/thread_shareability/thread_shareability_generic_owner_line_zero
    storage_dependencies/owned_returns/storage_dependency_owned_return_global
    storage_dependencies/owned_returns/storage_dependency_owned_return_qualified
    escape_analysis/local_reference_escapes/store_ref_local_global
    storage_dependencies/invalidation/storage_growth_through_ref_self
    escape_analysis/view_escapes/local_field_view_nonambient_return
    references/reference_arguments_and_values/ref_bool_condition
    references/reference_arguments_and_values/ref_bool_not_operand
    declarations/duplicates_and_shadowing/duplicate_bit_group_member
    typestate/flow_flag_state_machine
    # --- fixtures batch: checks beyond the seed list above ---
    ownership/affine_containers/affine_collection
    collections/array_literals/array_literal_arity
    collections/array_literals/array_literal_element
    control_flow/loops/assign_to_loop_var
    functions/calls/call_named_non_function
    functions/calls/call_non_function
    operators/arithmetic_and_shifts/compound_assign_nonnumeric
    declarations/constants_and_constructors/const_enum_member_value
    operators/comparisons/constant_comparison
    control_flow/conditions/constant_condition
    declarations/constants_and_constructors/construct_field_type
    declarations/constants_and_constructors/construct_field_container
    collections/dicts_and_sets/dict_key_mismatch
    collections/dicts_and_sets/dict_value_mismatch
    values/unused_values/discarded_call_result
    operators/arithmetic_and_shifts/division_by_zero
    operators/comparisons/double_negation
    operators/redundant_and_constant_logic/duplicate_condition
    functions/exports_and_annotations/duplicate_decorator
    collections/dicts_and_sets/duplicate_dict_key
    pattern_matching/match_scrutinees_and_arms/duplicate_match_arm
    collections/dicts_and_sets/duplicate_set_element
    declarations/duplicates_and_shadowing/duplicate_variant_field
    control_flow/loops/empty_iterable
    control_flow/loops/empty_range
    declarations/fields/field_access_on_primitive
    functions/calls/firm_arg_type_mismatch
    operators/comparisons/float_equality
    operators/redundant_and_constant_logic/identical_branches
    operators/redundant_and_constant_logic/identical_logical_operands
    operators/redundant_and_constant_logic/immediate_overwrite
    operators/indexing_and_slicing/index_non_indexable
    operators/indexing_and_slicing/index_out_of_bounds
    control_flow/loops/infinite_loop
    types/literals/literal_arg_type_mismatch
    types/literals/literal_assign_out_of_range
    operators/redundant_and_constant_logic/logical_constant_operand
    operators/arithmetic_and_shifts/modulo_by_zero
    operators/comparisons/negated_comparison
    operators/indexing_and_slicing/negative_index
    operators/arithmetic_and_shifts/negative_shift
    pattern_matching/patterns/nonbool_match_guard
    operators/arithmetic_and_shifts/nonnumeric_shift
    operators/arithmetic_and_shifts/oversized_shift
    control_flow/loops/range_bound_non_integral
    operators/redundant_and_constant_logic/redundant_arithmetic
    operators/comparisons/redundant_bool_compare
    operators/redundant_and_constant_logic/redundant_continue
    operators/redundant_and_constant_logic/self_arithmetic
    operators/redundant_and_constant_logic/self_assignment
    operators/comparisons/self_comparison
    collections/dicts_and_sets/set_element_mismatch
    operators/arithmetic_and_shifts/shift_by_zero
    operators/arithmetic_and_shifts/shift_non_integral
    types/strings/string_index_nonintegral
    control_flow/conditions/ternary_branch_mismatch
    declarations/unknown_names/unknown_field_access
    declarations/unknown_names/unknown_type_name
    declarations/unknown_names/unknown_type_name_generic
    control_flow/conditions/nonbool_condition_container
    types/optionals_and_null/nonbool_condition_optional
    collections/containers/container_element_index_mismatch
    control_flow/loops/loop_element_type
    types/strings/string_index_element_type
    collections/containers/container_count_condition
    types/named_and_structural_types/structural_return_condition
    types/named_and_structural_types/struct_field_structural_type
    collections/containers/container_assign_scalar
    types/named_and_structural_types/structural_return_mismatch
    collections/containers/membership_rhs_container
    collections/darrays/darray_push_type_mismatch
    collections/dicts_and_sets/dict_index_key_mismatch
    collections/dicts_and_sets/dict_index_scalar_projection
    types/named_and_structural_types/param_structural_type
    collections/containers/container_comparison
    types/casts/invalid_ctor_cast
    declarations/duplicates_and_shadowing/scoped_shadowing_type
    functions/calls/qualified_call_return_type
    collections/array_literals/nested_darray_literal_element
    declarations/unknown_names/namespace_used_as_value
    values/unused_values/unused_expression
    values/void_values/void_argument
    values/void_values/void_collection_element
    values/void_values/void_field_access
    values/void_values/void_index
    values/void_values/void_match_scrutinee
    values/void_values/void_operand
    values/void_values/void_unary_operand
    values/void_values/void_value_use
    operators/comparisons/ordering_non_numeric_tuple
    types/tuples/tuple_scalar_element_mismatch
    pattern_matching/patterns/tuple_pattern_arity
    pattern_matching/patterns/or_pattern_binding_mismatch
    pattern_matching/patterns/variant_of_other_enum_in_pattern
    types/tuples/tuple_var_scalar_mismatch
    types/tuples/tuple_return_scalar_mismatch
    types/tuples/tuple_arg_scalar_mismatch
    types/tuples/tuple_var_ordering
    types/tuples/tuple_var_arithmetic
    types/tuples/tuple_var_shift
    types/tuples/tuple_var_compound_assign
    regions/region_return_escapes/region_aggregate_return_escape
    regions/region_return_escapes/region_field_return_escape
    regions/region_return_escapes/region_branch_field_return_escape
    regions/region_return_escapes/region_match_return_escape
    regions/region_return_escapes/region_block_return_escape
    regions/region_return_escapes/region_index_return_escape
    regions/region_return_escapes/region_fixed_array_element_return_escape
    regions/region_return_escapes/region_match_local_return_escape
    regions/region_return_escapes/region_branch_tainted_aggregate_return
    collections/containers/container_var_scalar_mismatch
    collections/containers/container_var_ordering
    types/optionals_and_null/optional_var_scalar_mismatch
    collections/containers/container_count_scalar_mismatch
    operators/redundant_and_constant_logic/logical_structural_operand
    types/named_and_structural_types/nominal_arg_scalar_mismatch
    references/reference_authority_and_writes/field_arg_to_mutable_ref
    references/reference_arguments_and_values/ref_arg_value_param
    functions/calls/generic_operator_no_bound
    ownership/task_submission/parallel_rebind_threaded
    types/tuples/tuple_destructure_arity
    regions/region_return_escapes/region_return_escape
    regions/region_parameters/region_return_dependency
    declarations/unknown_names/private_global_access
    escape_analysis/view_escapes/local_view_escape
    collections/array_literals/array_literal_element_return
    collections/array_literals/array_literal_element_void_return
    error_handling/catch_and_propagation/try_propagation_module_scope
    regions/region_blocks_and_qualifiers/region_qualifier_out_of_scope
    types/optionals_and_null/optional_result_payload_compare
    pattern_matching/patterns/top_level_or_pattern_bindings
    pattern_matching/match_scrutinees_and_arms/wildcard_arm_not_final
    pattern_matching/match_scrutinees_and_arms/unreachable_variant_arm
    functions/calls/narrowed_arg_enum_declared
    pattern_matching/patterns/unknown_variant_pattern
    declarations/unknown_names/unknown_variant_value
    error_handling/catch_and_propagation/non_exhaustive_catch
    control_flow/loop_values_and_function_tails/value_block_jump_out
    control_flow/loop_values_and_function_tails/value_block_scope_order
    control_flow/loop_values_and_function_tails/value_block_shadow_declares
    ownership/value_threading/rebind_discard_target
    references/static_string_bindings/static_string_binding_return
    references/static_string_bindings/static_string_binding_argument
    references/static_string_bindings/static_string_binding_cstr_argument
    references/static_string_bindings/static_string_binding_declaration
    references/static_string_bindings/static_string_binding_ternary
    references/static_string_bindings/static_string_binding_inactive_alias
    control_flow/loop_values_and_function_tails/discarded_loop_value
    # --- the type's `mutable` is the write capability ---
    references/reference_capabilities/ref_rebind_value
    references/reference_capabilities/ref_legacy_readonly_source
    references/reference_capabilities/ref_argument_capability
    references/reference_capabilities/ref_readonly_path
    references/reference_capabilities/ref_global_capability
    references/reference_capabilities/ref_null_narrowing
    references/reference_arguments_and_values/ref_byte_pointer_store
    references/reference_capabilities/ref_builtin_struct_field
    references/reference_capabilities/ref_cast_capability
    references/reference_capabilities/ref_cast_argument
    references/reference_arguments_and_values/ref_cstr_out_param
    references/reference_bindings/ref_binding_from_value
    types/strings/string_family_decl
    types/strings/string_family_assign
    types/strings/string_family_arg
    types/strings/string_family_return
    types/strings/string_family_push
    types/strings/string_family_field
    types/strings/string_family_ternary
    types/strings/string_family_optional
    declarations/fields/element_assign_wording
    declarations/fields/field_assign_wording
    functions/calls/internal_runtime_carrier_param
    escape_analysis/aggregate_reference_escapes/aggregate_reference_return_escape
    escape_analysis/aggregate_reference_returns/aggregate_reference_return_local
    escape_analysis/aggregate_reference_returns/aggregate_reference_return_helper_escape
    escape_analysis/aggregate_reference_returns/aggregate_reference_return_helper_chain
    escape_analysis/aggregate_reference_returns/aggregate_reference_return_helper_local
    escape_analysis/aggregate_reference_returns/aggregate_reference_return_helper_assignment
    escape_analysis/aggregate_reference_escapes/aggregate_reference_multiple_lenders_escape
    escape_analysis/aggregate_reference_escapes/aggregate_reference_block_local_escape
    escape_analysis/aggregate_reference_escapes/aggregate_reference_field_return_escape
    escape_analysis/aggregate_reference_escapes/aggregate_reference_field_assign_escape
    escape_analysis/aggregate_reference_escapes/aggregate_reference_match_return_escape
    escape_analysis/aggregate_reference_escapes/aggregate_reference_loop_return_escape
    escape_analysis/aggregate_reference_escapes/aggregate_reference_branch_return_escape
    storage_dependencies/invalidation/storage_dependency_whole_assignment
    ownership/mutation_while_iterating/mutate_while_iterating_reassignment
    ownership/mutation_while_iterating/mutate_while_iterating_plus_eq
    ownership/mutation_while_iterating/mutate_while_iterating_field_chain
    ownership/mutation_while_iterating/mutate_while_iterating_enclosing_owner
    regions/region_blocks_and_qualifiers/auto_region_store_escape_nested
    regions/region_store_escapes/region_count_field_escape
    ownership/mutation_while_iterating/iter_owner_callee
    ownership/mutation_while_iterating/iter_mutref_expression_contexts
    storage_dependencies/invalidation/storage_dependency_field_replacement
    escape_analysis/local_reference_escapes/global_store_local_escape
    ownership/value_threading/lmut_field_bare_call
    storage_dependencies/owned_returns/storage_owned_return_module_scope
    references/reference_authority_and_writes/mutable_ref_return_readonly
    declarations/unresolved_names/module_alias_type_outside_its_module
    declarations/unresolved_names/qualified_type_names_nothing
    ownership/linear_handles/linear_value_block_leak
    ownership/affine_moves_and_scopes/affine_loop_nested_declaration
    ownership/linear_handles/linear_match_arm_local
    ownership/linear_handles/linear_value_branch_leak
    ownership/affine_moves_and_scopes/affine_match_projection
    declarations/unresolved_names/unknown_type_value_block
    types/generic_argument_counts/type_argument_count
    types/generic_argument_counts/generic_argument_count
    declarations/unresolved_names/bare_print_undefined
    ownership/affine_moves_and_scopes/affine_constant_conditional_move
    collections/array_literals/fixed_array_field
    collections/array_literals/zero_filled_array
    ownership/affine_moves_and_scopes/match_arm_move_tail
    types/casts/conversion_out_of_scope
    types/named_and_structural_types/enum_member_as_scalar
    functions/qualified_calls/qualified_call_argument_type
    declarations/duplicates_and_shadowing/duplicate_reopened_module_function
    declarations/fields/darray_unknown_method
    collections/containers/comprehension_into_reference_field
    types/optionals_and_null/optional_bind_requires_optional
    declarations/fields/sview_length_field
    ownership/value_threading/value_block_call_in_assignment
    ownership/value_threading/value_block_capture_body_local
    ownership/value_threading/lmut_argument_indexed_alias
    references/reference_authority_and_writes/parameter_field_arg_to_mutable_ref
    regions/region_store_escapes/unannotated_param_view_store
    declarations/string_constant_fields/string_literal_field
    declarations/string_constant_fields/constant_view_field
    references/reference_authority_and_writes/struct_copy_arg_to_allocating_callee
    ownership/value_threading/module_struct_copy_argument
    references/reference_authority_and_writes/call_result_arg_to_mutable_ref
    collections/array_literals/destructured_empty_array
    declarations/duplicates_and_shadowing/destructured_duplicate_local
    regions/region_store_escapes/constructor_named_receiver
    regions/region_store_escapes/threaded_receiver_view
    regions/region_store_escapes/scalar_darray_growth
    error_handling/catch_and_propagation/recovery_return_type
    collections/darrays/darray_push_nested_element
    collections/runtime_key_types/runtime_dict_sview_key_methods
    collections/containers/container_argument_spelling
    regions/region_store_escapes/region_parameter_view_store
    regions/region_store_escapes/region_parameter_view_assign
    regions/region_store_escapes/owned_region_caller_view
    functions/qualified_calls/number_for_address
    operators/indexing_and_slicing/text_branch_index_store
    collections/array_literals/empty_literal_view_field
    collections/array_literals/array_length_not_constant
    declarations/destructured_names/destructured_nested_shadow
    escape_analysis/unnamed_arrays/unnamed_array_view_return
    escape_analysis/unnamed_arrays/untyped_array_view_return
)
EXPECTS=(
    "integer literal 300 does not fit in u8"
    "variable \"q\" expects P, got int"
    "invalid cast from bool to i64"
    "redundant \`.cast[i32]\`: the operand already has type i32; remove the cast"
    "field \"a\" is immutable"
    "field \"f0\" is immutable"
    "condition must be bool, got void"
    "comparison requires numeric operands"
    "darray literal element expects i64, got static u8"
    "struct pattern expects struct \"Q\", got \"P\""
    "match arm expects enum \"E\", got \"G\""
    "must be the first statements of the function body"
    "undefined identifier \"result\""
    "dict keys cannot contain linear handles, got Guard"
    "set elements cannot contain linear handles, got Guard"
    "termination clause is unused"
    "cannot have a default value: it is verification-only"
    "storage type must be an explicit integer type, got bool"
    "value 300 does not fit storage type u8"
    "argument 1 to \"Phase__from_value\" expects u8, got bool"
    "argument 1 to \"number\" expects Channel, got int"
    "argument 1 to \"number\" expects Channel, got sview"
    "variable \"channel\" expects Channel, got int"
    "extern link_name \"abs\" for \"abs\" has a signature that conflicts"
    "raise requires the current function to return an error union"
    "region annotation \`@owner\` is only valid on a function return type; named values do not carry an independent region"
    "cannot be returned with a region-less type"
    "cannot infer the region of parameter \"queue\" for call to \"relay\""
    "return type expects darray[i32, row], got darray[i32, shape_out]"
    "argument 2 to \"same\" expects darray[i32, pair], got darray[i32, shape_after]"
    "region dependency facts were invalidated by destroy of region \"scratch\""
    "cannot allocate from destroyed region \"scratch\""
    "shadows the program-lived region of the same name"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "argument 1 to \"f\" expects sview, got static u8&"
    "storage dependency facts were invalidated by darray push"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "is not structurally shareable across threads"
    "storage dependency facts were invalidated by darray push"
    "storage dependency facts were invalidated by darray push"
    "storing a reference to function-local storage into longer-lived storage"
    "storage dependency facts were invalidated by darray push"
    "via return"
    "if condition must be bool, got mutable bool&"
    "not operator requires bool operand"
    "duplicate packed group member \"b\" in H.flags"
    "written in multiple branches and read after the join"
    # --- matching expected substrings for the batch above (index-aligned) ---
    "dict keys cannot contain linear handles, got Guard"
    "array literal expects 3 elements, got 2"
    "array literal element expects i64, got static u8"
    "assignment to loop variable \"i\" has no effect on iteration"
    "cannot call non-function value of type Point"
    "cannot call non-function value of type i64"
    "augmented assignment requires numeric operands"
    "const enum member \"Color\".\"Red\" value 300 does not fit storage type u8"
    "constant comparison is always false"
    "condition is always true"
    "struct literal field \"a\" expects i64, got static u8"
    "struct literal field \"rows\" expects darray[darray[i64]], got darray[darray[darray[i64]]]"
    "dict literal key 0 has type static u8&, expected i64"
    "dict literal value 0 has type static u8&, expected i64"
    "result of \"compute\" (returns i64) is discarded; assign it or discard explicitly with _ ="
    "division by zero"
    "double negation has no effect; use the value directly"
    "duplicate condition: this branch repeats an earlier condition and can never run"
    "duplicate @hot annotation on function \"f\" (first seen at line 1:2)"
    "dict literal has a duplicate key \"\""
    "match arm \"1\" is unreachable because an earlier arm already matches it"
    "set literal has a duplicate element \"\""
    "duplicate payload field \"x\" in enum variant \"E\".\"A\""
    "empty list literal requires an expected array or darray type"
    "for loop over an empty range never executes"
    "field access requires struct type, got i64"
    "argument 1 to \"g\" expects i64, got cstr"
    "floating-point equality comparison is unreliable; use a tolerance"
    "if and else branches are identical"
    "identical operands on both sides of \"and\""
    "value assigned to x is immediately overwritten"
    "indexing requires string, array, view, packed store, or reference type, got i64"
    "constant index 5 out of bounds for i64[3]"
    "'while true' loop never exits (no break or return in its body)"
    "argument 1 to \"g\" expects i64, got static u8"
    "integer literal 300 does not fit in u8"
    "logical operator with constant boolean operand"
    "modulo by zero"
    "negated equality comparison; use the opposite operator"
    "constant index -1 out of bounds for int[3]"
    "shift count is negative"
    "match arm guard must be bool, got i64"
    "operator requires numeric operands"
    "shift count is out of range for every integer width (valid range 0..63)"
    "for loop range requires integral bounds, got f64 and int"
    "redundant arithmetic: the literal operand makes this operation a no-op or a constant"
    "redundant comparison to a boolean literal; use the value (or its negation) directly"
    "redundant continue at end of loop body"
    "arithmetic of \"x\" with itself always yields a constant"
    "has no effect: target and value are identical"
    "with itself is always the same"
    "set literal element 0 has type static u8&, expected i64"
    "shift by zero has no effect"
    "operator requires integral operands"
    "index must be integral, got f64"
    "ternary branches are incompatible: i64 and static u8"
    "has no field \"z\""
    "unknown type \"mysterytype\""
    "unknown type \"mysterytype\""
    "if condition must be bool, got darray"
    "while condition must be bool, got i64"
    "variable \"n\" expects bool, got i64"
    "operator requires numeric operands"
    "variable \"x\" expects bool, got char"
    "if condition must be bool, got usize"
    "if condition must be bool, got darray"
    "if condition must be bool, got darray"
    "cannot assign int to darray[i64]"
    "return type expects darray[i64], got int"
    "membership operator requires a list literal or tokenset on the right-hand side, got darray[cstr]"
    "darray push expects i64, got static u8"
    "dict index expects key of type i64, got static u8"
    "optional reference to dictionary value"
    "if condition must be bool, got darray"
    "cannot compare darray[i64] and int"
    "invalid cast from int to bool"
    "operator requires numeric operands"
    "variable \"n\" expects bool, got i64"
    "darray literal element expects i64, got static u8"
    "\"M\" is a namespace; write M::geti"
    "expression statement has no effect; its result is discarded"
    "argument 1 to \"take\" expects i64, got void"
    "darray literal element expects i64, got void"
    "field access requires struct type, got void"
    "indexing requires string, array, view, packed store, or reference type, got void"
    "match requires an enum, const enum, error set, optional, integer, string, tuple, sequence, or struct value, got void"
    "operator requires numeric operands"
    "unary operator requires numeric operand"
    "cannot bind void expression to \"y\" (the initializer produces no value)"
    "comparison requires numeric operands"
    "darray literal element expects i64, got (_0: int, _1: int)"
    "tuple pattern expects 2 elements, got 3"
    "or-pattern alternatives must bind the same names"
    'nested match pattern expects enum "Right.Message", got "Wrong.Message"'
    "variable \"x\" expects i64, got (first: i64, second: i64)"
    "return type expects i64, got (first: i64, second: i64)"
    "argument 1 to \"g\" expects i64, got (first: i64, second: i64)"
    "comparison requires numeric operands"
    "operator requires numeric operands"
    "operator requires numeric operands"
    "augmented assignment requires numeric operands"
    "cannot return value: region dependency facts include local region"
    "cannot return value: region dependency facts include local region"
    "cannot return value: region dependency facts include local region"
    "escapes via return; the region is freed at scope exit"
    "escapes via return; the region is freed at scope exit"
    "cannot return value: region dependency facts include local region"
    "cannot return value: region dependency facts include local region"
    "cannot return value: region dependency facts include local region \"scratch\""
    "value backed by scope-owned region \"scratch\" escapes via return; the region is freed at block exit"
    "variable \"x\" expects i64, got darray[i64]"
    "comparison requires numeric operands"
    "variable \"y\" expects i64, got i64"
    "variable \"n\" expects bool, got usize"
    "logical operator requires bool operands"
    "argument 1 to \"g\" expects i64, got Box"
    "argument 1 to \"bump\" expects mutable S&, got S"
    "argument 1 to \"sink\" expects C, got mutable C&"
    "operator requires numeric operands"
    "cannot assign (_0: i64, _1: i64) to i64"
    "tuple destructuring expects 3 bindings, got 2"
    "escapes via return; the region is freed at scope exit"
    "cannot return value: region dependency facts include local region \"r\""
    "\"A.counter\" is private to module \"A\""
    "view of local \"scratch\" escapes via return; the array dies at scope exit"
    "array literal element expects i64, got static u8"
    "array literal element expects void, got int"
    "cannot propagate AErr from a function returning BErr"
    "unknown region qualifier \"a\""
    "cannot compare i64? and i64: unwrap the optional first"
    "top-level or-pattern alternatives that bind names are not supported"
    "wildcard match arm must be the final arm"
    "is unreachable because an earlier arm already matches it"
    "argument 1 to \"require_right\" expects Right, got Root"
    "enum \"Shape\" has no variant \"Nope\""
    "enum \"Shape\" has no variant \"Nope\""
    "non-exhaustive catch over Problem; missing Problem.Second"
    "may not jump out of a value block (docs/119 E5); a block ends only in its tail value"
    "undefined identifier \"z\""
    "value block may not mutate the outer binding \"x\" (docs/119 E4)"
    "undefined assignment target \"_\" (use = to introduce a new local; <- requires an existing mutable target)"
    "return type expects sview, got static u8&"
    "argument 1 to \"take\" expects sview, got static u8&"
    "argument 1 to \"take_c\" expects cstr, got static u8&"
    "variable \"t\" expects sview, got static u8&"
    "ternary branches are incompatible: static u8& and sview"
    "argument 1 to \"Bytes.inspect\" expects sview, got static u8&"
    "accumulator loop result \`valid\` is discarded; make the loop the final expression of its block"
    # --- the type's `mutable` is the write capability ---
    "cannot assign int to i64&"
    "\"r\" was initialized from a read-only reference, so its \`mutable\` makes it rebindable, not writable"
    "argument 1 to \"poke\" expects mutable u8&, got static u8&"
    "cannot mutate through readonly ref"
    "global \"g\" expects mutable u8&, got static u8&"
    "argument 1 to \"poke\" expects mutable void&, got void&"
    "cannot store a byte pointer (static u8&) through a byte reference"
    "\"region\" was initialized from a read-only reference, so its \`mutable\` makes it rebindable, not writable"
    "cannot assign void& to mutable void&?"
    "argument 1 to \"poke\" expects mutable void&, got void&"
    "cannot assign int to cstr"
    'variable "scan" expects Scan&, got Scan'
    "variable \"a\" expects sview, got cstr"
    "cannot assign sview to cstr"
    "argument 1 to \"take\" expects darray[u8], got cstr"
    "return type expects cstr, got darray[u8]"
    "darray push expects sview, got cstr"
    "struct literal field \"name\" expects sview, got cstr"
    "ternary branches are incompatible: cstr and sview"
    "variable \"a\" expects sview?, got cstr"
    "cannot assign bool to i64"
    "cannot assign bool to i64"
    "internal runtime carrier type \"DynArrayView\" is not supported in user-facing code"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "returning an aggregate or helper result that contains a reference into function-local storage"
    "storage dependency facts were invalidated by reassignment of xs"
    "cannot mutate \"xs\" while it is being iterated: reassignment of xs"
    "cannot mutate \"xs\" while it is being iterated: darray push of xs"
    "items\" while it is being iterated"
    "items\" while it is being iterated: reassignment of"
    'value escapes its inferred region via store into longer-lived storage'
    'value in region "scratch" is stored into longer-lived region'
    'by mutable reference while "p.items" is being iterated: the callee may push/clear/replace it through "p"'
    'cannot pass "xs" by mutable reference while it is being iterated: the callee may push/clear/relocate its buffer'
    "view \"r\" cannot be used: storage dependency facts were invalidated by reassignment of"
    'storing a reference to function-local storage into longer-lived storage'
    'mutation of `lmut` value "report.cache" must be a reassignment'
    'view "source" cannot be used: storage dependency facts were invalidated by mutable borrow of doc by Tracks.grow'
    "return type expects mutable Node& | MemoryError, got Node&"
    'unknown type "Nested::Count"'
    'unknown type "Missing::Count"'
    'linear value "g" must be consumed before scope exit'
    'declared outside the loop is consumed on every iteration'
    'must be consumed before scope exit'
    'linear value "g" must be consumed before scope exit'
    'cannot be used: usage facts were consumed by argument to call'
    'unknown type "Mystery"'
    'expects 1 type arguments, got 2'
    'expects 0 generic arguments, got 1'
    'undefined identifier "print"'
    'linear value "first" must be consumed before scope exit'
    'field access requires struct type, got u32[3]'
    'array literal expects 4 elements, got 1'
    'a bare `move` statement discards the moved value'
    'field access requires struct type, got u32'
    'default argument expects i64, got Levels.Mode'
    'argument 1 to "Other.inspect" expects i64, got sview'
    'duplicate declaration "Things.helper" (already defined as func)'
    'struct "DynArray" has no field "insert"'
    'comprehension has no region to allocate in'
    'requires an optional or nullable reference (refstate fact nullable), got'
    "struct \"StringView\" has no field \"length\""
    "value block may not mutate the outer binding \"table\" through a call (docs/119 E4)"
    "capture \"size\" names no binding in scope (docs/119 E11)"
    '`lmut` argument "table" aliases another argument of the same call'
    "argument 1 to \"note\" expects mutable Rows&, got Rows"
    "parameter \"subject\" is borrowed from the caller with no region, so it is not known to outlive region \"source\""
    "field access requires struct type, got u8"
    'struct "StringView" has no field "length"'
    'cannot infer the region of parameter "rows" for call to "note"'
    'argument 1 to "Demo.note" expects mutable Demo.Rows&, got Demo.Rows'
    'argument 1 to "bump" expects mutable S&, got S'
    "empty list literal requires an expected array or darray type"
    'duplicate local "first" (already defined as local)'
    "value escapes its inferred region via store into longer-lived storage through argument 1"
    "value escapes its inferred region via store into longer-lived storage through argument 1"
    "value in region \"<inferred>\" is stored into longer-lived region \"<region of views>\""
    "return type expects i64, got bool"
    "darray push expects darray[i64], got int"
    "runtime-backed dict keys must be cstr"
    "argument 1 to \"take\" expects i64, got darray[i64]"
    "parameter \"inputs\" is borrowed from the caller with no region, so it is not known to outlive region \"r\""
    "parameter \"fresh\" is borrowed from the caller with no region, so it is not known to outlive region \"r\""
    "field \"values\" lives in region \"memory\", but this value lives in a region the caller provides"
    'argument 1 to "fill" expects mutable void&, got uintptr'
    'cannot assign to read-only view index result'
    'empty list literal requires an expected array or darray type'
    "array size must be a compile-time integer"
    "declares a new local that shadows the outer local"
    "view of an array that no name holds escapes via return"
    "returning an aggregate or helper result that contains a reference into function-local storage"
)
# The effect-permission fixtures, appended to both arrays.
source "$(dirname -- "${BASH_SOURCE[0]}")/diagnostics_fixture_inventory_effects.sh"
# The fixtures of containers that grow in the wrong region or in none.
source "$(dirname -- "${BASH_SOURCE[0]}")/diagnostics_fixture_inventory_growth.sh"
# The fixtures of structs and optionals given by their address, and of names that externs share.
source "$(dirname -- "${BASH_SOURCE[0]}")/diagnostics_fixture_inventory_structs_and_externs.sh"
# The fixtures of programs that once passed the check and were then declined or miscompiled.
source "$(dirname -- "${BASH_SOURCE[0]}")/diagnostics_fixture_inventory_refused_bodies.sh"
