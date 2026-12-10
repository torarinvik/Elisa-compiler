# The effect-permission diagnostic fixtures (`can[...]` rows and grants), appended to the
# parallel NAMES and EXPECTS arrays of diagnostics_fixture_inventory.sh, which sources this file.
NAMES+=(
    functions/effect_permissions/ungranted_panic
    functions/effect_permissions/ungranted_effect_call
    functions/effect_permissions/ungranted_extern_effect_call
    functions/effect_permissions/unknown_permission_member
    functions/effect_permissions/ungranted_forward_inferred_effect_call
    functions/effect_permissions/ungranted_inferred_effect_call
    functions/effect_permissions/fn_value_effect_row
    functions/effect_permissions/fn_value_effect_row_arg
    functions/redundant_effect_grants/redundant_inline_grant
    functions/redundant_effect_grants/redundant_block_grant
)
EXPECTS+=(
    "warning: panic requires can[Abort]"
    "call to \"g\" requires can[Abort]"
    "call to \"emit\" requires can[Console]"
    "permission \"Console\" has no member \"Read\""
    "call to \"callee\" requires can[Console]"
    "call to \"h\" requires can[Abort]"
    "variable \"g\" expects fn(i64) -> i64, got fn(i64) -> i64 can[Global]"
    "argument 1 to \"apply\" expects fn(i64) -> i64, got fn(i64) -> i64 can[Memory]"
    "inline can grants can[Atomics.Load, Global.Read] redundantly"
    "can block grants can[Atomics.Load, Global.Read] redundantly"
)
