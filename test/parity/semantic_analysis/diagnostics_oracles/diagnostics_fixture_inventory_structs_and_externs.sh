# The fixtures of structs and optionals given by their address, and of functions that share a
# name with an extern or an export, appended to the parallel NAMES and EXPECTS arrays of
# diagnostics_fixture_inventory.sh, which sources this file.
NAMES+=(
    references/reference_arguments_and_values/value_given_by_address
    references/reference_arguments_and_values/optional_given_by_address
    operators/arithmetic_and_shifts/compound_assign_optional_field
    functions/exports_and_annotations/export_beside_function
    declarations/duplicates_and_shadowing/extern_definition_result
    declarations/duplicates_and_shadowing/extern_definition_result_in_module
)
EXPECTS+=(
    'argument 1 to "scaled" expects Pair, got stack Pair&'
    'argument 1 to "left_of" expects Pair&, got stack Pair?&'
    'augmented assignment requires numeric operands'
    'exported symbol "inner_name" collides with existing func'
    'extern function "next_number" declaration does not match implementation'
    'extern function "next_number" declaration does not match implementation'
)
