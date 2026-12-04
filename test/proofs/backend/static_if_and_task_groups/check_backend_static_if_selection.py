"""Admit the source-linked static-if branch-selection policy proof."""
from __future__ import annotations

import hashlib
import json
import os
import argparse
from pathlib import Path
import re
import subprocess
import sys

SHARED_HELPERS = Path(__file__).resolve().parents[2] / "shared_helpers"
sys.path.insert(0, str(SHARED_HELPERS))
from proof_product_gate import require_current_product, source_include_closure
from static_if_source_inspection import source_code, compact, function_section, direct_children, declarations
from static_if_fixture_checks import require_static_runtime_block_identity, require_static_function_filter_identity, require_static_call_context_identity
from static_if_backend_checks import require_selector_layout, require_backend_position_identity

argument_parser = argparse.ArgumentParser()
argument_parser.add_argument("--source-only", action="store_true",
                             help="check source bindings without requiring the proof/compiler artifacts")
ARGS = argument_parser.parse_args()


ROOT = Path(__file__).resolve().parents[4]
PROVER = Path(os.environ.get("ELISA_PROOF_ROOT", ROOT.parent / "elisa-proof")).resolve()
HERE = Path(__file__).resolve().parent
BIN = Path(os.environ.get("ELISA_PROOF_BIN", PROVER / "build/elisa-proof")).resolve(strict=not ARGS.source_only)
BRANCH_TAGS = ROOT / "src/parser/ast/static_if_branch.elisa"
PARSER_FACADE = ROOT / "src/parser/parser.elisa"
PARSER_CORE = ROOT / "src/parser/core/parser_core.elisa"
PARSER_CORE_MEMBER_TABLES = ROOT / "src/parser/core/parser_core_member_tables.elisa"
PARSER_TOKENS = ROOT / "src/parser/parser_tokens.elisa"
PARSER_DECL = ROOT / "src/parser/declarations/parser_decl.elisa"
PARSER_DECL_IMPL = ROOT / "src/parser/declarations/parser_decl_impl.elisa"
PARSER_DECL_MODULE = ROOT / "src/parser/declarations/parser_decl_module.elisa"
PARSER_STMT = ROOT / "src/parser/statements/parser_stmt.elisa"
PARSER_TYPES_ENTRY = ROOT / "src/parser/core/parser_types_entry.elisa"
BACKEND_FACADE = ROOT / "src/backend/types/registry/codegen_struct_reg.elisa"
CODEGEN_MODULE = ROOT / "src/backend/module_emission/codegen_module.elisa"
CODEGEN_STMT = ROOT / "src/backend/statements/codegen_stmt_blocks_exprs.elisa"
CODEGEN_TABLE = ROOT / "src/backend/types/registry/codegen_struct_table.elisa"
CODEGEN_DECL_HOISTING = ROOT / "src/backend/declarations/codegen_decl_hoisting.elisa"
DRIVER_UNSAFE = ROOT / "src/driver/interface_and_unsafe_reports/elisac_emit_unsafe_report.elisa"
DRIVER_UNSAFE_SEGMENTS = ROOT / "src/driver/interface_and_unsafe_reports/elisac_emit_unsafe_report_segments.elisa"
POLICY = ROOT / "src/backend/compile_time_evaluation/codegen_static_if_policy.elisa"
SELECTOR = ROOT / "src/backend/compile_time_evaluation/codegen_static_if.elisa"
MEXT = ROOT / "src/semantic/resolution/modules_and_visibility/check_module_extension_target.elisa"
FILE_VIEW = ROOT / "src/semantic/infrastructure/semantic_loop_view.elisa"
STATIC_IF_CONDITION = ROOT / "src/semantic/static_evaluation/check_static_if_condition.elisa"
FULL_PIPELINE = ROOT / "src/semantic/semantic_api/full_pipeline.elisa"
DRIVER_AST_DECL = ROOT / "src/driver/ast_summary/elisac_emit_ast_decl.elisa"
STATIC_RUNTIME = ROOT / "src/semantic/static_evaluation/check_static_runtime_stmt.elisa"
STATIC_RUNTIME_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_block_runtime_call_line_reset_rejected.elisa"
STATIC_RUNTIME_NESTED_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_if_inside_bare_static_runtime.elisa"
STATIC_RUNTIME_INACTIVE_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_if_inactive_nested_bare_static.elisa"
STATIC_RUNTIME_SIBLING_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_runtime_sibling_static_name.elisa"
STATIC_RUNTIME_IMPORT_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_block_imported_runtime_call.elisa"
STATIC_RUNTIME_SMOKE = ROOT / "test/parity/modules_and_visibility/static_branches/static_if_runtime_call_smoke.sh"
STATIC_FN_FILTER_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_scopes/static_function_nested_offset_filter.elisa"
STATIC_FN_FILTER_SMOKE = ROOT / "test/parity/modules_and_visibility/static_branches/static_function_nested_offset_filter_smoke.sh"
STATIC_CALL_CONTEXT = ROOT / "src/semantic/static_evaluation/check_static_call_context.elisa"
STATIC_CALL_CONTEXT_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_scopes/static_call_context_module_identity.elisa"
STATIC_CALL_CONTEXT_SMOKE = ROOT / "test/parity/modules_and_visibility/static_branches/static_call_context_module_identity_smoke.sh"
LEXICAL_MODULE_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_if_condition_lexical_module.elisa"
LEXICAL_MODULE_SMOKE = ROOT / "test/parity/modules_and_visibility/static_branches/static_if_condition_lexical_module_smoke.sh"
TRY_FALLIBLE = ROOT / "src/semantic/error_handling/raise_and_try/check_try_fallible.elisa"
BACKEND_ID_FIXTURE = ROOT / "test/repro/modules_and_visibility/static_if_and_blocks/static_if_same_line_heads.elisa"
MANUAL_FILE_LITERAL = ROOT / "test/repro/code_generation/gpu_and_host_targets/cpu_optional_goal_allocation_probe.elisa"
POSITIVE = HERE / "backend_static_if_selection.elisa"
NEGATIVE = HERE / "backend_static_if_selection_rejected.elisa"

PROOF_PROCESS_TIMEOUT_SECONDS = 60
ELISA_INDENT_WIDTH = 4
POSITIVE_NAMES = {
    "every_branch_kind_has_its_exact_action",
    "a_chain_head_starts_fresh_even_after_a_selected_outer_arm",
    "an_unsatisfied_chain_continuation_evaluates_its_condition",
    "an_unsatisfied_fallback_is_selected_without_folding_a_condition",
    "a_satisfied_chain_skips_a_continuation",
    "a_satisfied_chain_skips_its_fallback",
    "condition_selection_matches_foldability_and_truth",
    "an_unfoldable_condition_is_not_selected",
    "a_zero_condition_is_not_selected",
}
NEGATIVE_NAMES = {
    "false_claim_chain_head_is_suppressed_by_a_prior_selection",
    "false_claim_unsatisfied_continuation_is_skipped",
    "false_claim_unsatisfied_fallback_is_skipped",
    "false_claim_satisfied_fallback_is_selected",
}

if not __debug__:
    raise SystemExit("run without Python -O")


def require_branch_kind_contract() -> None:
    branch_text = compact(BRANCH_TAGS.read_text())
    expected = (
        "moduleStaticIfBranch:public:constenumKindofu32:ChainHead"
        "ChainContinuationFallbackconstTOP_LEVEL_DEPTH:u32=0"
        "constNESTING_LEVEL_STEP:u32=1constCONDITION_FALSE_VALUE:i64=0"
    )
    if expected not in branch_text:
        raise SystemExit("shared static-if branch tags or named depth/false constants changed")
    parser_facade = compact(PARSER_FACADE.read_text())
    backend_facade = compact(BACKEND_FACADE.read_text())
    if 'include"./ast/static_if_branch.elisa"' not in parser_facade:
        raise SystemExit("parser no longer includes the shared static-if branch tags")
    backend_order = [
        backend_facade.find('include"../../compile_time_evaluation/codegen_static_if_policy.elisa"'),
        backend_facade.find('include"../../compile_time_evaluation/codegen_static_if.elisa"'),
    ]
    if any(position < 0 for position in backend_order) or backend_order != sorted(backend_order):
        raise SystemExit("backend must include the policy before the selector; branch tags come through Parser")


def require_parser_emission() -> None:
    declaration = compact(function_section(PARSER_DECL.read_text(), "capture_static_if_condition"))
    expected = (
        "branch_kind:StaticIfBranch::Kind=StaticIfBranch::Kind.ChainHeadifis_chain_headelseStaticIfBranch::Kind.ChainContinuation"
        "parser.static_if_kinds<-parser.static_if_kinds.push(branch_kind)"
    )
    if expected not in declaration:
        raise SystemExit("parser must derive typed tags for static-if and static-elif row kinds")
    fallback = compact(function_section(PARSER_DECL.read_text(), "record_static_else"))
    if "StaticIfBranch::Kind.Fallback" not in fallback or "push(2)" in fallback:
        raise SystemExit("parser fallback rows must use the shared named branch kind")
    if "StaticIfBranch::TOP_LEVEL_DEPTH" not in compact(PARSER_CORE_MEMBER_TABLES.read_text()):
        raise SystemExit("parser static-if nesting must start at the named top-level depth")
    for path in (PARSER_DECL_IMPL, PARSER_STMT):
        text = compact(path.read_text())
        if "static_if_depth<-parser.static_if_depth+StaticIfBranch::NESTING_LEVEL_STEP" not in text:
            raise SystemExit(f"{path.name} must use the named static-if nesting increment")
        if "static_if_depth<-parser.static_if_depth-StaticIfBranch::NESTING_LEVEL_STEP" not in text:
            raise SystemExit(f"{path.name} must use the named static-if nesting decrement")


def require_static_if_row_alignment() -> None:
    columns = ("static_if_conds", "static_if_modules", "static_if_lines", "static_if_offsets", "static_if_kinds", "static_if_depths")
    append_values = {
        "capture_static_if_condition": ("condition_expr", "parser.current_module", "branch_line", "branch_offset", "branch_kind", "parser.static_if_depth"),
        "record_static_else": ("(Ast::Expr.Absent)", "parser.current_module", "branch_line", "branch_offset", "StaticIfBranch::Kind.Fallback", "parser.static_if_depth"),
    }
    for function_name, values in append_values.items():
        section = compact(function_section(PARSER_DECL.read_text(), function_name))
        fragments = [f"parser.{column}<-parser.{column}.push({value})" for column, value in zip(columns, values)]
        positions = [section.find(fragment) for fragment in fragments]
        if any(position < 0 for position in positions) or positions != sorted(positions):
            raise SystemExit(f"{function_name} must append all six static-if row columns in lockstep")
        if any(section.count(fragment) != 1 for fragment in fragments):
            raise SystemExit(f"{function_name} must append each static-if row column exactly once")
    parser_core = compact(PARSER_CORE.read_text())
    constructor = compact(PARSER_CORE_MEMBER_TABLES.read_text())
    for column in columns:
        if constructor.count(f"{column}:[]") != 1:
            raise SystemExit(f"parser constructor must initialize the {column} row column exactly once")
    if "static_if_kinds:mutabledarray[StaticIfBranch::Kind]" not in parser_core:
        raise SystemExit("parser must keep static-if tags in the closed branch-kind enum")
    if "static_if_offsets:mutabledarray[u32]" not in parser_core:
        raise SystemExit("parser must preserve the static-head offset alongside every static-if row")
    if "static_if_modules:mutabledarray[sview@source]" not in parser_core:
        raise SystemExit("parser must preserve the lexical module for each static-if row")
    token_types = compact(PARSER_TOKENS.read_text())
    if "static_if_kinds:darray[StaticIfBranch::Kind]" not in token_types:
        raise SystemExit("Ast::File must keep static-if tags in the closed branch-kind enum")
    if "static_if_offsets:darray[u32]" not in token_types:
        raise SystemExit("Ast::File must carry the static-head offsets alongside every static-if row")
    if "static_if_modules:darray[sview@source]" not in token_types:
        raise SystemExit("Ast::File must preserve each static-if condition's lexical module")
    entry = compact(function_section(PARSER_TYPES_ENTRY.read_text(), "parse_file_seeded"))
    positions = [entry.find(f"{column}:parser.{column}") for column in columns]
    if any(position < 0 for position in positions) or positions != sorted(positions):
        raise SystemExit("Ast::File construction must transfer all static-if row columns in lockstep")
    if any(entry.count(f"{column}:parser.{column}") != 1 for column in columns):
        raise SystemExit("Ast::File construction must transfer each static-if row column exactly once")
    file_view = compact(FILE_VIEW.read_text())
    if "static_if_offsets:file.static_if_offsets" not in file_view:
        raise SystemExit("semantic Ast::File rewrites must preserve static-if head offsets")
    if "static_if_modules:file.static_if_modules" not in file_view:
        raise SystemExit("semantic Ast::File rewrites must preserve static-if lexical modules")
    if "static_if_offsets:[]" not in compact(MANUAL_FILE_LITERAL.read_text()):
        raise SystemExit("manual Ast::File fixtures must initialize the static-if head offset column")
    if "static_if_modules:[]" not in compact(MANUAL_FILE_LITERAL.read_text()):
        raise SystemExit("manual Ast::File fixtures must initialize the static-if module column")

    branch_row = compact(function_section(MEXT.read_text(), "mext_branch_row"))
    extension_identity = compact(function_section(MEXT.read_text(), "mext_is_extension"))
    extension_parser = compact(function_section(PARSER_DECL_MODULE.read_text(), "module_declaration"))
    collector = compact(function_section(MEXT.read_text(), "mext_collect"))
    entrypoint = compact(function_section(MEXT.read_text(), "check_module_extension_target"))
    if not all(fragment in branch_row for fragment in (
            "static_if_offsets:darray[u32]&",
            "position:Ast::Pos",
            "static_if_lines[row]==position.line",
            "static_if_offsets[row]==position.offset",
            "return-1ifselected>=0")) or not all(fragment in collector for fragment in (
            "static_if_offsets:darray[u32]&",
            "mext_branch_row(static_if_lines,static_if_offsets,scoped_pos)",
            "mext_collect(module_body,annotations,static_if_lines,static_if_offsets")) or \
            "file.static_if_offsets" not in entrypoint or not all(fragment in extension_identity for fragment in (
            'annotation.owner=="__compiler_extension_module"',
            "annotation.name==name",
            "annotation.line==pos.line",
            "annotation.offset==pos.offset")) or \
            'offset:token.start' not in extension_parser or \
            'owner:"__compiler_extension_module",name:name,line:token.line,module:name,offset:token.start' not in extension_parser:
        raise SystemExit("module-extension tracking must match exact scoped-head and declaration positions, preserving ambiguity")


def require_policy_source() -> None:
    policy_text = compact(POLICY.read_text())
    declarations = (
        "constenumActionofu8:SkipSelectFallbackEvaluateCondition",
        "defrow_action(kind:StaticIfBranch::Kind,previously_satisfied:bool)->Action:",
        "ensurekind==StaticIfBranch::Kind.ChainHeadimpliesresult==Action.EvaluateCondition",
        "ensurekind==StaticIfBranch::Kind.ChainContinuationandnotpreviously_satisfiedimpliesresult==Action.EvaluateCondition",
        "ensurekind==StaticIfBranch::Kind.Fallbackandnotpreviously_satisfiedimpliesresult==Action.SelectFallback",
        "ensurepreviously_satisfiedandkind!=StaticIfBranch::Kind.ChainHeadimpliesresult==Action.Skip",
        "returnAction.Skipifpreviously_satisfiedandkind!=StaticIfBranch::Kind.ChainHead",
        "returnAction.EvaluateConditionifkind==StaticIfBranch::Kind.ChainHeadorkind==StaticIfBranch::Kind.ChainContinuation",
        "returnAction.SelectFallbackifkind==StaticIfBranch::Kind.Fallback",
        "returnAction.Skip",
        "defcondition_selects_branch(condition_ok:bool,condition_value:i64)->bool:",
        "returncondition_okandcondition_value!=StaticIfBranch::CONDITION_FALSE_VALUE",
    )
    if any(fragment not in policy_text for fragment in declarations):
        raise SystemExit("shared static-if policy must reset heads, skip satisfied chains, and match every row kind")
    if "kind==0" in policy_text or "kind==1" in policy_text or "kind==2" in policy_text:
        raise SystemExit("static-if policy reintroduced numeric branch tags")


def require_static_if_callers() -> None:
    declaration = compact(function_section(PARSER_DECL_IMPL.read_text(), "static_if_declaration"))
    declaration_steps = (
        "matched_head:bool=parser.peek()==TokenKind.Iforparser.peek()==TokenKind.Elif",
        "is_chain_head:bool=parser.peek()==TokenKind.If",
        "parser<-parser.advance_if(matched_head)",
        "parser<-parser.capture_static_if_condition(head.line,head.start,is_chain_head)canGlobal{Read,Write}ifmatched_head",
        "parser<-parser.record_static_else(head.line,head.start)ifnotmatched_head",
        "parser<-parser.accept_if(TokenKind.Else,notmatched_head)",
        "parser.static_if_depth<-parser.static_if_depth+StaticIfBranch::NESTING_LEVEL_STEP",
        "parser<-parser.parse_scoped_block(out,head)canGlobal{Read,Write}",
        "parser.static_if_depth<-parser.static_if_depth-StaticIfBranch::NESTING_LEVEL_STEP",
        "has_continuation<-parser.peek()==TokenKind.Staticand(parser.peek_at(1)==TokenKind.Eliforparser.peek_at(1)==TokenKind.Else)",
    )
    positions = [declaration.find(fragment) for fragment in declaration_steps]
    if any(position < 0 for position in positions) or positions != sorted(positions):
        raise SystemExit("declaration static-if caller must classify head/continuation/fallback and bracket nested depth")
    statement = compact(function_section(PARSER_STMT.read_text(), "statement_inner"))
    statement_steps = (
        "ifkind==TokenKind.Static:",
        "ifparser.peek_at(1)==TokenKind.Iforparser.peek_at(1)==TokenKind.Eliforparser.peek_at(1)==TokenKind.Else:",
        "static_chain_head:bool=parser.peek()==TokenKind.If",
        "static_matched_head:bool=parser.peek()==TokenKind.Iforparser.peek()==TokenKind.Elif",
        "parser<-parser.advance_if(static_matched_head)",
        "parser<-parser.capture_static_if_condition(static_head.line,static_head.start,static_chain_head)canGlobal{Read,Write}ifstatic_matched_head",
        "parser<-parser.record_static_else(static_head.line,static_head.start)ifnotstatic_matched_head",
        "parser<-parser.accept_if(TokenKind.Else,notstatic_matched_head)",
        "parser.static_if_depth<-parser.static_if_depth+StaticIfBranch::NESTING_LEVEL_STEP",
        "parser=parser.parse_block()",
        "parser.static_if_depth<-parser.static_if_depth-StaticIfBranch::NESTING_LEVEL_STEP",
    )
    positions = [statement.find(fragment) for fragment in statement_steps]
    if any(position < 0 for position in positions) or positions != sorted(positions):
        raise SystemExit("statement static-if caller must classify its branch and bracket the parsed nested depth")
    for source, name in ((declaration, "declaration"), (statement, "statement")):
        if source.count("parser.static_if_depth<-parser.static_if_depth+StaticIfBranch::NESTING_LEVEL_STEP") != 1:
            raise SystemExit(f"{name} static-if caller must increment its nesting depth once")
        if source.count("parser.static_if_depth<-parser.static_if_depth-StaticIfBranch::NESTING_LEVEL_STEP") != 1:
            raise SystemExit(f"{name} static-if caller must decrement its nesting depth once")


def require_proof_shapes() -> None:
    if declarations(POSITIVE) != POSITIVE_NAMES or declarations(NEGATIVE) != NEGATIVE_NAMES:
        raise SystemExit("static-if proof declaration inventory changed")
    if 'include "../../../../src/parser/ast/static_if_branch.elisa"' not in POSITIVE.read_text():
        raise SystemExit("positive proof must include the parser's exact branch-tag source")
    if 'include "../../../../src/backend/compile_time_evaluation/codegen_static_if_policy.elisa"' not in POSITIVE.read_text():
        raise SystemExit("positive proof must include the backend's exact policy source")
    if POSITIVE.read_text().splitlines()[:3] != [
        "# Proofs include and verify the exact branch policy consumed by the backend.",
        'include "../../../../src/parser/ast/static_if_branch.elisa"',
        'include "../../../../src/backend/compile_time_evaluation/codegen_static_if_policy.elisa"',
    ]:
        raise SystemExit("positive proof source-link includes must remain first and direct")


require_branch_kind_contract()
require_parser_emission()
require_static_if_row_alignment()
require_backend_position_identity(BACKEND_ID_FIXTURE=BACKEND_ID_FIXTURE, CODEGEN_DECL_HOISTING=CODEGEN_DECL_HOISTING, CODEGEN_MODULE=CODEGEN_MODULE, CODEGEN_STMT=CODEGEN_STMT, CODEGEN_TABLE=CODEGEN_TABLE, DRIVER_AST_DECL=DRIVER_AST_DECL, DRIVER_UNSAFE=DRIVER_UNSAFE, DRIVER_UNSAFE_SEGMENTS=DRIVER_UNSAFE_SEGMENTS, FULL_PIPELINE=FULL_PIPELINE, PARSER_DECL_IMPL=PARSER_DECL_IMPL, SELECTOR=SELECTOR, STATIC_IF_CONDITION=STATIC_IF_CONDITION, STATIC_RUNTIME_SMOKE=STATIC_RUNTIME_SMOKE)
require_static_runtime_block_identity(STATIC_RUNTIME=STATIC_RUNTIME, STATIC_RUNTIME_FIXTURE=STATIC_RUNTIME_FIXTURE, STATIC_RUNTIME_IMPORT_FIXTURE=STATIC_RUNTIME_IMPORT_FIXTURE, STATIC_RUNTIME_INACTIVE_FIXTURE=STATIC_RUNTIME_INACTIVE_FIXTURE, STATIC_RUNTIME_NESTED_FIXTURE=STATIC_RUNTIME_NESTED_FIXTURE, STATIC_RUNTIME_SIBLING_FIXTURE=STATIC_RUNTIME_SIBLING_FIXTURE, STATIC_RUNTIME_SMOKE=STATIC_RUNTIME_SMOKE)
require_static_function_filter_identity(CODEGEN_MODULE=CODEGEN_MODULE, PARSER_DECL=PARSER_DECL, STATIC_FN_FILTER_FIXTURE=STATIC_FN_FILTER_FIXTURE, STATIC_FN_FILTER_SMOKE=STATIC_FN_FILTER_SMOKE)
require_static_call_context_identity(LEXICAL_MODULE_FIXTURE=LEXICAL_MODULE_FIXTURE, LEXICAL_MODULE_SMOKE=LEXICAL_MODULE_SMOKE, STATIC_CALL_CONTEXT=STATIC_CALL_CONTEXT, STATIC_CALL_CONTEXT_FIXTURE=STATIC_CALL_CONTEXT_FIXTURE, STATIC_CALL_CONTEXT_SMOKE=STATIC_CALL_CONTEXT_SMOKE, TRY_FALLIBLE=TRY_FALLIBLE)
require_policy_source()
require_selector_layout(SELECTOR=SELECTOR)
require_static_if_callers()
require_proof_shapes()

if ARGS.source_only:
    print("source_bound=True parser_rows=6 static_if_policy=True selector=True offsets=True modules=True")
    raise SystemExit(0)

try:
    product = require_current_product(BIN, PROVER)
except (OSError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as error:
    raise SystemExit(f"proof-product provenance check failed: {error}") from error
if product.get("compile_mode") != "strict":
    raise SystemExit("static-if policy proofs require a strict proof build")

stage1_product = Path(product["compiler"]["product"]["path"]).resolve(strict=True)
stage1_provenance = Path(str(stage1_product) + ".provenance.json").resolve(strict=True)
inputs = list(dict.fromkeys([
    BIN,
    BIN.with_name(BIN.name + ".manifest.json"),
    BIN.with_name(BIN.name + ".manifest.json.sha256"),
    PROVER / "ELISA_COMPILER_REV",
    stage1_product,
    stage1_provenance,
    Path(__file__),
    SHARED_HELPERS / "proof_product_gate.py", *source_include_closure([FULL_PIPELINE]),
    HERE / "static_if_source_inspection.py", HERE / "static_if_fixture_checks.py", HERE / "static_if_backend_checks.py",
    BRANCH_TAGS,
    PARSER_FACADE,
    PARSER_CORE,
    PARSER_CORE_MEMBER_TABLES,
    PARSER_TOKENS,
    PARSER_DECL,
    PARSER_DECL_MODULE,
    PARSER_DECL_IMPL,
    PARSER_STMT,
    PARSER_TYPES_ENTRY,
    BACKEND_FACADE,
    CODEGEN_MODULE,
    CODEGEN_STMT,
    CODEGEN_TABLE,
    CODEGEN_DECL_HOISTING,
    MEXT,
    FILE_VIEW,
    STATIC_IF_CONDITION,
    FULL_PIPELINE,
    DRIVER_AST_DECL,
    MANUAL_FILE_LITERAL,
    POLICY,
    SELECTOR,
    DRIVER_UNSAFE,
    DRIVER_UNSAFE_SEGMENTS,
    STATIC_RUNTIME,
    STATIC_RUNTIME_FIXTURE,
    STATIC_RUNTIME_NESTED_FIXTURE,
    STATIC_RUNTIME_INACTIVE_FIXTURE,
    STATIC_RUNTIME_SIBLING_FIXTURE,
    STATIC_RUNTIME_SMOKE,
    STATIC_FN_FILTER_FIXTURE,
    STATIC_FN_FILTER_SMOKE,
    STATIC_CALL_CONTEXT,
    STATIC_CALL_CONTEXT_FIXTURE,
    STATIC_CALL_CONTEXT_SMOKE,
    LEXICAL_MODULE_FIXTURE,
    LEXICAL_MODULE_SMOKE,
    TRY_FALLIBLE,
    BACKEND_ID_FIXTURE,
    POSITIVE,
    NEGATIVE,
    *source_include_closure([POSITIVE, NEGATIVE]),
]))
hashes_before = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}


def replay(path: Path) -> tuple[int, dict]:
    process = subprocess.run([str(BIN), "--json", str(path)], capture_output=True,
                             text=True, timeout=PROOF_PROCESS_TIMEOUT_SECONDS)
    report = json.loads(process.stdout)
    assert report["summary"]["semantic_errors"] == 0, report.get("semantic_diagnostics")
    assert not report["trust"]["trusted_assumptions"]
    assert report["replay"]["gaps"] == 0
    assert report["replay"]["certificates"] == report["replay"]["replayed"]
    assert report["trust"]["kernel_replayed_certificates"] == report["replay"]["replayed"]
    return process.returncode, report


code, positive = replay(POSITIVE)
assert code == 0 and positive["status"] == positive["verification_state"] == "proved"
assert positive["summary"]["declarations"] == len(POSITIVE_NAMES)
assert positive["summary"]["obligations"] == positive["summary"]["proven"]
assert {row["name"] for row in positive["declaration_details"] if row.get("verified")} == POSITIVE_NAMES
assert not positive["findings"]

code, negative = replay(NEGATIVE)
assert code == 1 and negative["status"] == negative["verification_state"] == "failed"
assert negative["summary"]["declarations"] == len(NEGATIVE_NAMES)
assert {row["name"] for row in negative["findings"]} == NEGATIVE_NAMES
assert all(row["kind"] == "ensure-unproven" and row["status"] in ("unknown", "disproved")
           for row in negative["findings"])
assert not NEGATIVE_NAMES & {row["name"] for row in negative["declaration_details"] if row.get("verified")}

assert hashes_before == {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}
assert require_current_product(BIN, PROVER) == product
print(json.dumps({
    "admitted": True,
    "scope": "source-linked static-if kind/action policy, fold-failure behavior, and depth-local chain reset",
    "positive_declarations": sorted(POSITIVE_NAMES),
    "negative_controls_refused": sorted(NEGATIVE_NAMES),
    "replayed_certificates": positive["replay"]["replayed"],
    "proof_revision": product["proof"].get("head"),
    "compiler_revision": product["compiler"].get("source_revision"),
    "sources_sha256": hashes_before,
}, sort_keys=True))
