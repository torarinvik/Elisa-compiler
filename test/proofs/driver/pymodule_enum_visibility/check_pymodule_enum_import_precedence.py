"""Source-only binding checks for PyModule enum import and root fallback order."""
from __future__ import annotations

from pathlib import Path


ROOT = Path(__file__).resolve().parents[4]
DEFAULTS = ROOT / "src/driver/pymodule/default_arguments/defaults/alias_targets.elisa"


def compact_function(source: str, name: str) -> str:
    lines = source.splitlines()
    start = next((index for index, line in enumerate(lines) if line.startswith(f"def {name}(") ), None)
    if start is None:
        raise SystemExit(f"missing production helper {name}")
    end = next((index for index in range(start + 1, len(lines)) if lines[index].startswith("def ")), len(lines))
    code = []
    for line in lines[start:end]:
        code.append(line.split("#", 1)[0])
    return "".join("".join(line.split()) for line in code)


source = DEFAULTS.read_text(encoding="utf-8") + DEFAULTS.with_name("enum_import_resolution.elisa").read_text(encoding="utf-8")
# docs/language/types_and_control_flow/imports.md: a selective import beats a wildcard
# import, and two visible imports of one kind that disagree are ambiguous.
imports = compact_function(source, "pymodule_default_visible_enum_import")
selective_first = imports.find("pymodule_default_enum_import_of_kind(file,enum_name,lexical_owner,true)")
wildcard_second = imports.find("pymodule_default_enum_import_of_kind(file,enum_name,lexical_owner,false)")
if not (0 <= selective_first < wildcard_second):
    raise SystemExit("import lookup must try selective imports before wildcard imports")
nearest = compact_function(source, "pymodule_default_enum_import_of_kind")
if not all(fragment in nearest for fragment in (
    "continueifnotpymodule_default_alias_scope_matches(import_annotation.module,lexical_owner)",
    "best<-(true,true,best.owner)",
)):
    raise SystemExit("import lookup must be scoped and refuse two imports of one kind that disagree")

import_target = compact_function(source, "pymodule_default_import_target_module_path")
# An alias gives a module a second name, so `using Alias` and `using Alias::Name` import
# from the alias target, read nearest module first like any module path
# (docs/language/types_and_control_flow/module-aliases.md).
if "pymodule_default_resolve_alias_target_path(file,target,lexical_owner," not in import_target:
    raise SystemExit("import sources must be read through visible aliases, nearest module first")

enum_value = compact_function(source, "pymodule_default_enum_value")
lexical = enum_value.find("whilecandidate_owner!=")
visible_import = enum_value.find("visible_import:(found:bool")
root_candidate = enum_value.find("top_level_member:(declared:bool")
if not (lexical >= 0 and root_candidate > lexical and visible_import > root_candidate):
    raise SystemExit("enum default lookup order must be the lexical chain, the top level, then imports")
imported_member_success = enum_value.find("return(true,imported_member.value)ifimported_member.foundandnotimported_member.ambiguous")
imported_member_failure = enum_value.find("return(false,0)", imported_member_success + 1)
if not (imported_member_success >= 0 and imported_member_failure > imported_member_success):
    raise SystemExit("a selected imported enum with a missing variant must fail closed")

fixtures = {
    "root-over-selective": (
        "test/repro/python_modules/enum_lookup/pymodule_root_beats_selective_import.elisa",
        "High = 41",
        "High = 47",
        "using Values::ImportedMode",
        '"default": "47"',
    ),
    "top-level-beats-imported": (
        "test/repro/python_modules/enum_lookup/pymodule_top_level_beats_imported_default.elisa",
        "High = 43",
        "High = 75",
        "using WildcardValues\nusing SelectiveValues::Mode\nusing SelectiveValues::Level",
        '"default": "43"',
    ),
    "missing-import-falls-through": (
        "test/repro/python_modules/enum_lookup/pymodule_missing_wildcard_enum_root_fallback.elisa",
        "const enum OtherMode of i64",
        "High = 97",
        "using Values",
        '"default": "97"',
    ),
}
for case, (relative, first, second, imports_text, expected) in fixtures.items():
    fixture = (ROOT / relative).read_text(encoding="utf-8")
    if not all(fragment in fixture for fragment in (first, second, imports_text)):
        raise SystemExit(f"{case} fixture lost its distinct source/import/root candidates")
    smoke = (ROOT / "test/parity/python_modules/enum_defaults" / f"pymodule_{'root_beats_selective_import' if case == 'root-over-selective' else 'top_level_beats_imported_default' if case == 'top-level-beats-imported' else 'missing_wildcard_enum_root_fallback'}_smoke.sh").read_text(encoding="utf-8")
    if expected not in smoke:
        raise SystemExit(f"{case} smoke no longer asserts the chosen candidate")

missing_variant = (ROOT / "test/repro/python_modules/enum_lookup/pymodule_imported_enum_missing_variant_root_present.elisa").read_text(encoding="utf-8")
if not all(fragment in missing_variant for fragment in (
    "const enum Mode of i64:\n            Available = 41",
    "const enum Mode of i64:\n    High = 97",
    "using Values::Mode",
    "value: i64 = Mode.High",
)):
    raise SystemExit("missing-variant fixture no longer distinguishes imported and root enums")

alias_sources = (ROOT / "test/repro/python_modules/module_alias_lookup/pymodule_alias_import_source_spelling.elisa").read_text(encoding="utf-8")
if not all(fragment in alias_sources for fragment in (
    "High = 41",
    "High = 47",
    "using RealSelective as F\nusing F::SelectiveMode",
    "High = 61",
    "High = 67",
    "using RealWildcard as W\nusing W",
)):
    raise SystemExit("selective/wildcard alias-source fixture must distinguish expanded and raw candidates")
alias_smoke = (ROOT / "test/parity/python_modules/name_lookup/pymodule_alias_import_source_spelling_smoke.sh").read_text(encoding="utf-8")
if '"default": "47"' not in alias_smoke or '"default": "67"' not in alias_smoke:
    raise SystemExit("alias-source smoke must assert that the top-level declarations beat the imports")

nested_wildcards = (ROOT / "test/repro/python_modules/enum_lookup/pymodule_inherited_wildcard_precedes_local.elisa").read_text(encoding="utf-8")
if not (
    nested_wildcards.find("using LocalValues") < nested_wildcards.find("using ParentValues")
    and "High = 73" in nested_wildcards
    and "High = 17" in nested_wildcards
):
    raise SystemExit("nested wildcard fixture must put the nearer using first in source with distinct values")
nested_smoke = (ROOT / "test/parity/python_modules/name_lookup/pymodule_inherited_wildcard_precedes_local_smoke.sh").read_text(encoding="utf-8")
if 'undefined identifier "Mode"' not in nested_smoke:
    # Two wildcards supplying one name are ambiguous; neither the inherited nor the local
    # import may win silently.
    raise SystemExit("nested wildcard smoke must assert the ambiguity refusal")

defaults_source = (ROOT / "src/driver/pymodule/default_arguments/defaults.elisa").read_text(encoding="utf-8")
visible_alias = compact_function(defaults_source, "pymodule_default_visible_module_alias")
if not (
    'annotation.name!="__using_alias"orannotation.owner!=name' in visible_alias
    and "pymodule_default_module_alias_branch_selection(file,index)" in visible_alias
    and "pymodule_default_module_alias_nearer_or_precedes(file,index,selected_index)" in visible_alias
    and "return(selected_index,false)" in visible_alias
    and "pymodule_default_alias_scope_matches(annotation.module,lexical_owner)" in visible_alias
):
    # docs/language/types_and_control_flow/module-aliases.md: an alias "can be used in that
    # module and in every module inside it", "cannot be used beside that module or above it",
    # and the nearest declaring module's alias hides the others.
    raise SystemExit("module alias lookup must be module-scoped, nearest-first and branch-aware")
prior_alias = compact_function(defaults_source, "pymodule_default_visible_prior_module_alias")
if not (
    "annotation.offset>=before_offset" in prior_alias
    and "pymodule_default_module_alias_branch_selection(file,index)" in prior_alias
    and "pymodule_default_module_alias_nearer_or_precedes(file,index,selected_index)" in prior_alias
    and "pymodule_default_alias_scope_matches(annotation.module,lexical_owner)" in prior_alias
    and "return(selected_index,false)" in prior_alias
):
    raise SystemExit("alias target canonicalization must use the nearest active earlier alias in scope")
sibling_alias = (ROOT / "test/repro/python_modules/module_alias_lookup/pymodule_sibling_module_alias_qualifier.elisa").read_text(encoding="utf-8")
if not all(fragment in sibling_alias for fragment in (
    "module AliasDecl:",
    "High = 41",
    "using Provider as V",
    "module V:",
    "High = 97",
    "module Caller:",
    "V::Mode.High",
)):
    raise SystemExit("sibling module-alias fixture must distinguish the out-of-scope alias from the raw module")
sibling_smoke = (ROOT / "test/parity/python_modules/name_lookup/pymodule_sibling_module_alias_qualifier_smoke.sh").read_text(encoding="utf-8")
if '"default": "97"' not in sibling_smoke:
    # The alias in AliasDecl cannot be used beside AliasDecl, so Caller's `V` is the root module.
    raise SystemExit("sibling alias smoke must assert the root module, not the out-of-scope alias")

# A same-named real module must not preempt a nearer `using Other as Mode`
# alias when both modules declare the requested enum leaf.
same_leaf_alias = (ROOT / "test/repro/python_modules/module_alias_lookup/pymodule_alias_module_same_leaf.elisa").read_text(encoding="utf-8")
if not all(fragment in same_leaf_alias for fragment in (
    "module Mode:",
    "Closed = 1",
    "module Other:",
    "Ready = 57",
    "using Other as Mode",
    "Mode::Kind.Ready",
)):
    raise SystemExit("same-leaf alias fixture must distinguish a real module from its nearer alias")
same_leaf_smoke = (ROOT / "test/parity/python_modules/enum_defaults/pymodule_selective_enum_defaults_smoke.sh").read_text(encoding="utf-8")
if '"default": "57"' not in same_leaf_smoke or "alias_wins(value: int = 57)" not in same_leaf_smoke:
    raise SystemExit("same-leaf alias smoke must assert the alias target's distinct enum value")
qualifier_resolution = compact_function(DEFAULTS.read_text(encoding="utf-8") + DEFAULTS.with_name("enum_import_resolution.elisa").read_text(encoding="utf-8"), "pymodule_default_enum_qualifier_matches_owner")
lexical_enum_check = qualifier_resolution.find("iflexical_enum_path_foundandpymodule_default_module_path_declares_enum")
alias_target_check = qualifier_resolution.find("returntarget_match.matchesandtarget_match.contains_enumiftarget_match.resolved")
if not (
    "alias_is_nearer" in qualifier_resolution
    and "notalias_is_nearer" in qualifier_resolution
    and lexical_enum_check >= 0
    and alias_target_check > lexical_enum_check
):
    # A lexical module path is tried first only when no alias declared in a nearer module
    # carries the same name; the nearest declaration of the name wins either way.
    raise SystemExit("qualified enum resolution must let a nearer alias hide an ancestor module")
ancestor_alias = (ROOT / "test/repro/python_modules/module_alias_lookup/pymodule_nearer_alias_shadows_ancestor.elisa").read_text(encoding="utf-8")
if not all(fragment in ancestor_alias for fragment in (
    "module Outer:",
    "module Mode:",
    "High = 11",
    "module Inner:",
    "High = 73",
    "using Actual as Mode",
    "Mode::Kind.High",
)):
    raise SystemExit("ancestor-alias fixture must distinguish lexical and rewritten module candidates")
ancestor_alias_smoke = (ROOT / "test/parity/python_modules/name_lookup/pymodule_nearer_alias_shadows_ancestor_smoke.sh").read_text(encoding="utf-8")
if '"default": "73"' not in ancestor_alias_smoke or "nearer_alias_wins(value: int = 73)" not in ancestor_alias_smoke:
    raise SystemExit("the nearer alias must be the asserted candidate ahead of the ancestor module")

sibling_import = (ROOT / "test/repro/python_modules/enum_lookup/pymodule_sibling_selective_import_root_precedence.elisa").read_text(encoding="utf-8")
if not all(fragment in sibling_import for fragment in (
    "High = 97",
    "module ImportSite:",
    "High = 41",
    "from Provider import Mode",
    "module Consumer:",
    "Mode.High",
)):
    raise SystemExit("sibling selective-import fixture must distinguish the sibling's import from root")
sibling_import_smoke = (ROOT / "test/parity/python_modules/name_lookup/pymodule_sibling_selective_import_root_precedence_smoke.sh").read_text(encoding="utf-8")
if '"default": "97"' not in sibling_import_smoke:
    raise SystemExit("sibling import smoke must assert that a sibling's import is not visible")

missing_selective = (ROOT / "test/repro/python_modules/enum_lookup/pymodule_missing_selective_enum_root_fallback.elisa").read_text(encoding="utf-8")
if not all(fragment in missing_selective for fragment in (
    "const enum OtherMode of i64",
    "const enum Mode of i64",
    "High = 97",
    "from Provider import Mode",
    "Mode.High",
)):
    raise SystemExit("missing selective-enum fixture must leave a distinct root enum fallback")
missing_selective_smoke = (ROOT / "test/parity/python_modules/enum_defaults/pymodule_missing_selective_enum_root_fallback_smoke.sh").read_text(encoding="utf-8")
if '"default": "97"' not in missing_selective_smoke:
    raise SystemExit("missing selective-enum smoke must assert root fallback")

print('{"source_bound": true, "contracts": 11, "precedence_cases": 10}')
