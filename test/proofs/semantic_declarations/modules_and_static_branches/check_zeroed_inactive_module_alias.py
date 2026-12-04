"""Bind zeroed module-alias selection to alias scopes and definite/possible import views."""
from __future__ import annotations

from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[4]
SEMANTIC = (ROOT / "src/semantic/type_checks/void_and_zeroed_values/check_uninitialized_zeroed.elisa").read_text() + (ROOT / "src/semantic/type_checks/void_and_zeroed_values/check_zeroed_alias_paths.elisa").read_text()
IMPORTS = (ROOT / "src/semantic/resolution/modules_and_visibility/semantic_import_visibility.elisa").read_text() + (ROOT / "src/semantic/resolution/modules_and_visibility/semantic_import_candidate_visibility.elisa").read_text()
ALIAS_SCOPES = (ROOT / "src/semantic/resolution/modules_and_visibility/module_paths/module_alias_scopes.elisa").read_text()
UNKNOWN_TYPES = (ROOT / "src/semantic/resolution/names/check_unknown_type_name.elisa").read_text()
BACKEND_MODULE = (ROOT / "src/backend/module_emission/codegen_module.elisa").read_text()
TYPE_ALIASES = (ROOT / "src/semantic/type_checks/void_and_zeroed_values/check_uninitialized_zeroed/type_aliases.elisa").read_text()
CALLEE_OWNER = (ROOT / "src/semantic/type_checks/void_and_zeroed_values/check_zeroed_value_positions.elisa").read_text()
FIXTURE = (ROOT / "test/repro/zeroed_initialization/nested_module_aliases/zeroed_inactive_module_alias.elisa").read_text()
NESTED_FIXTURE = (ROOT / "test/repro/zeroed_initialization/nested_module_aliases/zeroed_module_alias_inside_its_module.elisa").read_text()
OUTSIDE_FIXTURE = (ROOT / "test/fixtures/diagnostics/declarations/unresolved_names/module_alias_type_outside_its_module.neg.elisa").read_text()
PRECEDENCE_FIXTURE = (ROOT / "test/repro/zeroed_initialization/nested_module_aliases/zeroed_nested_alias_precedence.elisa").read_text()
POSSIBLE_FIXTURE = (ROOT / "test/repro/zeroed_initialization/nested_module_aliases/zeroed_possible_module_alias_order.elisa").read_text()
SMOKE = (ROOT / "test/parity/ownership_and_borrowing/references_and_nullability/zeroed_reference_safety_smoke.sh").read_text()
ALIAS_SMOKE = (ROOT / "test/parity/ownership_and_borrowing/references_and_nullability/zeroed_module_alias_scope_smoke.sh").read_text()


def function_source(source: str, name: str) -> str:
    match = re.search(
        rf"(?ms)^        def {re.escape(name)}\(.*?(?=^        def |^    public:|\Z)",
        source,
    )
    if match is None:
        raise SystemExit(f"missing source-bound helper {name}")
    return match.group(0)


resolver = function_source(SEMANTIC, "zeroed_expand_using_module_path")
alias_precedence = function_source(SEMANTIC, "zeroed_alias_registration_precedes")
shared_alias_precedence = function_source(IMPORTS, "semantic_possible_import_alias_precedes")
nearest_scope = function_source(ALIAS_SCOPES, "nearest_module_alias_scope")
if not all(fragment in nearest_scope for fragment in (
    "table.definite_import_annotations",
    "table.possible_import_annotations",
    "semantic_import_scope_visible(row.module, scope)",
    "row.module.len > nearest.len",
)):
    raise SystemExit("a module alias must be looked up from the use outward, the nearest declaring module first")
if "table <- check_module_alias_type_heads(type_expression, current_module, table)" not in UNKNOWN_TYPES:
    raise SystemExit("a type path through an alias declared out of scope must be an unknown type")
if "resolve_module_alias_targets(top, structs)" not in BACKEND_MODULE:
    raise SystemExit("the backend must read an alias target from the module that declares the alias")
if "table.using_alias_rows" in resolver or not all(fragment in resolver for fragment in (
    "nearest_module_alias_scope(module_path[0], owner, table)",
    "alias.module != nearest.scope",
    "table.protocol_annotations.count",
    "table.definite_import_annotations",
    "table.possible_import_annotations",
    "zeroed_alias_registration_precedes(alias_index, selected_order_index, table)",
    "selected_ambiguous <- true if not order.known or order.precedes",
    "possible_can_shadow <- true if not order.known or order.precedes",
    "selected_order_index",
)):
    raise SystemExit("zeroed alias resolution must select the registration winner in the nearest declaring module and fail closed on a winning possible alias")
if not all(fragment in alias_precedence for fragment in (
    "left_index >= table.protocol_annotations.count",
    "left_alias: Ast::EnumAnnotation = table.protocol_annotations[left_index]",
    "right_alias: Ast::EnumAnnotation = table.protocol_annotations[right_index]",
    "semantic_possible_import_alias_precedes(left_alias, right_alias, table)",
    "-> (known: bool, precedes: bool)",
    "return (false, false)",
)) or not all(fragment in shared_alias_precedence for fragment in (
    "both_definite: bool",
    "semantic_possible_import_alias_is_definite(left, table)",
    "semantic_possible_import_alias_is_definite(right, table)",
    "branch_relation.shared_prefix",
    "if not right_is_branch:",
    "if not left_is_branch:",
    "left.offset < right.offset",
    "not both_definite",
)):
    raise SystemExit("zeroed alias ordering must delegate to the shared definite/possible registration comparator")

if "def zeroed_resolve_type_alias_chain" not in TYPE_ALIASES or \
        "zeroed_expand_using_module_path(module_path, resolution_module, table, path_invalid)" not in TYPE_ALIASES:
    raise SystemExit("qualified zeroed type aliases must use the branch-aware module resolver")
if "zeroed_expand_using_module_path(module_path, path_owner, table, path_invalid)" not in CALLEE_OWNER:
    raise SystemExit("qualified zeroed callees must use the branch-aware module resolver")
if not all(fragment in IMPORTS for fragment in (
    "def semantic_import_alias_is_static_branch",
    'marker.name == "__using_alias_static_branch"',
)):
    raise SystemExit("zeroed alias selection must share the static-branch identity policy")
if not all(fragment in FIXTURE for fragment in (
    "using Safe as Pick",
    "static if false:",
    "using Wrong as Pick",
    "type Plain = i64",
    "type Plain = sview",
    "Pick::Plain = zeroed",
    "using Safe as DirectBranchPick",
    "using Safe as BranchFirstPick",
    "DirectBranchPick::Plain = zeroed",
    "BranchFirstPick::Plain = zeroed",
    "NestedBranchPick::Plain = zeroed",
    "static if true:\n    static if true:\n        using Safe as NestedBranchPick\n    using Safe as NestedBranchPick",
)):
    raise SystemExit("inactive/active alias fixture must cover an untaken competitor and repeated same-target registrations")
if "zeroed_inactive_module_alias.elisa" not in ALIAS_SMOKE:
    raise SystemExit("zeroed alias smoke must exercise the inactive competing module alias")
if not NESTED_FIXTURE.startswith("""# A module alias names a nested module inside the module that declares it, and a type read
# through it is checked like the type itself: a zeroed `sview` is refused.
module Outer:
    module Views:
        type BorrowedText = sview

    using Views as NestedAlias

    def invalid_text() -> i64:
        text: NestedAlias::BorrowedText = zeroed
"""):
    raise SystemExit("nested-alias fixture must declare the alias under Outer and use it inside Outer")
if "    zeroed_module_alias_inside_its_module.elisa \\\n" not in SMOKE:
    raise SystemExit("zeroed safety must cover an alias used inside the module that declares it")
if not all(fragment in OUTSIDE_FIXTURE for fragment in (
    "module Outer:",
    "    using Views as Nested",
    "def count() -> i64:\n    value: Nested::Count = 3",
)):
    raise SystemExit("the paired diagnostic fixture must use an alias outside the module that declares it")
if not all(fragment in PRECEDENCE_FIXTURE for fragment in (
    "using Safe as Pick",
    "using Wrong as Hidden",
    "module Outer:",
    "    using Wrong as Pick",
    "    using Safe as Hidden",
    "        using Mixed as InnerPick",
    "value: Pick::Plain = zeroed",
    "value: Hidden::Plain = zeroed",
    "value: InnerPick::Plain = zeroed",
)) or "zeroed_nested_alias_precedence.elisa" not in ALIAS_SMOKE:
    raise SystemExit("zeroed alias smoke must cover the nearest alias and a target read from its declaring module")
if not all(fragment in POSSIBLE_FIXTURE for fragment in (
    "UNRESOLVED_TARGET_FLAG",
    "using Wrong as PossibleFirst",
    "using Safe as PossibleFirst",
    "using Safe as PossibleLater",
    "using Wrong as PossibleLater",
    "PossibleFirst::Plain = zeroed",
    "PossibleLater::Plain = zeroed",
    "using Safe as NearerPossible",
    "        using Wrong as NearerPossible",
    "NearerPossible::Plain = zeroed",
    "using Wrong as NestedPossibleLater",
    "using Safe as NestedPossibleLater",
    "NestedPossibleLater::Plain = zeroed",
)) or "zeroed_possible_module_alias_order.elisa" not in ALIAS_SMOKE or "invalid_zeroed_count" not in ALIAS_SMOKE:
    raise SystemExit("zeroed possible-alias fixture must distinguish same-module, nearer-module and hidden possible aliases")
if 'invalid_zeroed_count" == "3"' not in ALIAS_SMOKE:
    raise SystemExit("zeroed possible-alias smoke must expect the two same-module and the nearer-module diagnostics")
