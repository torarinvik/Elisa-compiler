# The fixtures of containers that grow in the wrong region, or with no region to grow into,
# appended to the parallel NAMES and EXPECTS arrays of diagnostics_fixture_inventory.sh, which
# sources this file.
NAMES+=(
    regions/growth_inside_regions/region_nested_growth_escape
    regions/growth_inside_regions/region_param_growth_escape
    regions/growth_inside_regions/arena_grow_escape
    regions/growth_inside_regions/by_value_growth_region
)
EXPECTS+=(
    "darray push allocates into function-scoped region"
    "darray push allocates into function-scoped region"
    "grows a non-local darray from local arena \"arena\""
    "darray push has no region to grow into"
)
