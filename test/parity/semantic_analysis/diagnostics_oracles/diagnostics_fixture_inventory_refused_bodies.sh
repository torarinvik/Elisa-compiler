# The fixtures of programs that the checker once let pass and the backend then declined, or
# compiled into something else than they say, appended to the parallel NAMES and EXPECTS arrays
# of diagnostics_fixture_inventory.sh, which sources this file.
NAMES+=(
    control_flow/value_blocks/absent_catch_arm
    error_handling/catch_and_propagation/raise_alternative_dropped
    references/null_arguments/several_nulls
)
EXPECTS+=(
    'catch expression arms are incompatible: i64 and null'
    'is a value here and is never raised'
    'refers to overlapping memory'
)
