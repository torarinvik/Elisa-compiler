# The fixtures of structs and optionals given by their address, appended to the parallel NAMES
# and EXPECTS arrays of diagnostics_fixture_inventory.sh, which sources this file.
NAMES+=(
    references/reference_arguments_and_values/value_given_by_address
    references/reference_arguments_and_values/optional_given_by_address
    operators/arithmetic_and_shifts/compound_assign_optional_field
)
EXPECTS+=(
    'argument 1 to "scaled" expects Pair, got stack Pair&'
    'argument 1 to "left_of" expects Pair&, got stack Pair?&'
    'augmented assignment requires numeric operands'
)
