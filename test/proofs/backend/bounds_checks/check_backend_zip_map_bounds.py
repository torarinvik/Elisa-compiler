"""Admit source-bound proof that zip_map validates each source extent before indexing."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

SHARED_HELPERS = Path(__file__).resolve().parents[2] / "shared_helpers"
sys.path.insert(0, str(SHARED_HELPERS))
from proof_product_gate import require_current_product, source_include_closure, read_runtime_split_source

parser = argparse.ArgumentParser()
parser.add_argument("--source-only", action="store_true", help="check source and theorem bindings without proof-product replay")
args = parser.parse_args()

ROOT = Path(__file__).resolve().parents[4]
PROVER = Path(os.environ.get("ELISA_PROOF_ROOT", ROOT.parent / "elisa-proof")).resolve(strict=not args.source_only)
HERE = Path(__file__).resolve().parent
BIN = Path(os.environ.get("ELISA_PROOF_BIN", PROVER / "build/elisa-proof")).resolve(strict=not args.source_only)
SOURCE = ROOT / "src/backend/calls/codegen_call_named.elisa"
GUARDS = ROOT / "src/backend/statements/codegen_guards.elisa"
INTERNED_TYPES = ROOT / "src/backend/types/registry/codegen_interned_types.elisa"
LLVM_TYPES = ROOT / "src/backend/types/codegen_llvm_types.elisa"
RUNTIME_DECL = ROOT / "src/backend/types/registry/codegen_runtime_decl.elisa"
LLVM_C = ROOT / "src/backend/llvm_c.elisa"
COLLECTIONS = ROOT / "elisacore_std/collections.elisa"
POSITIVE = HERE / "backend_zip_map_bounds.elisa"
NEGATIVE = HERE / "backend_zip_map_bounds_rejected.elisa"
POSITIVE_NAMES = {
    "zip_index_is_inside_every_view",
    "zip_loop_initial_index_is_within_destination",
    "zip_loop_step_preserves_all_view_bounds",
    "source_count_guard_accepts_a_covering_view",
    "source_count_guard_rejects_a_short_view",
    "zero_destination_has_no_loop_index",
}
NEGATIVE_NAMES = {
    "false_claim_short_source_covers_destination",
    "false_claim_source_guard_accepts_short_view",
    "false_claim_zip_loop_step_stays_strictly_below_destination",
}


def compact(text: str) -> str:
    return "".join("".join(line.split("#", 1)[0].split()) for line in text.splitlines())


def function_section(source: str, name: str) -> str:
    matches = list(re.finditer(rf"(?m)^([ \t]*)def {re.escape(name)}\(", source))
    if len(matches) != 1:
        raise SystemExit(f"expected exactly one function named {name}")
    match = matches[0]
    indent = match.group(1)
    following = re.search(rf"(?m)^{re.escape(indent)}def [A-Za-z_][A-Za-z0-9_]*\(", source[match.end():])
    end = match.end() + following.start() if following else len(source)
    return source[match.start():end]


def declarations(path: Path) -> set[str]:
    return set(re.findall(r"(?m)^def ([A-Za-z_][A-Za-z0-9_]*)\(", path.read_text()))


zip_map = compact(function_section(SOURCE.read_text(), "emit_call_named"))
zip_steps = (
    'ifcallee_name=="zip_map"andarguments.count==4:',
    'zip_dst_data:LLVMValueRef=LLVMBuildExtractValue(builder,zip_dst,0,"zip_map.dst.data")',
    'zip_src1_data:LLVMValueRef=LLVMBuildExtractValue(builder,zip_src1,0,"zip_map.src1.data")',
    'zip_src2_data:LLVMValueRef=LLVMBuildExtractValue(builder,zip_src2,0,"zip_map.src2.data")',
    'zip_total:LLVMValueRef=darray_size_value_i64(LLVMBuildExtractValue(builder,zip_dst,1,"zip_map.total.raw"),ctx,builder,"zip_map.total")',
    'zip_src1_total:LLVMValueRef=darray_size_value_i64(LLVMBuildExtractValue(builder,zip_src1,1,"zip_map.src1.total.raw"),ctx,builder,"zip_map.src1.total")',
    'zip_src2_total:LLVMValueRef=darray_size_value_i64(LLVMBuildExtractValue(builder,zip_src2,1,"zip_map.src2.total.raw"),ctx,builder,"zip_map.src2.total")',
    'emit_required_count_available_guard(zip_total,zip_src1_total,m,ctx,builder)',
    'emit_required_count_available_guard(zip_total,zip_src2_total,m,ctx,builder)',
    'zip_index:LLVMValueRef=build_entry_alloca(builder,zip_i64,"zip_map.i")',
    '_=LLVMBuildStore(builder,LLVMConstInt(zip_i64,0,0),zip_index)',
    'zip_function:LLVMValueRef=LLVMGetBasicBlockParent(LLVMGetInsertBlock(builder))',
    'zip_cond:LLVMBasicBlockRef=LLVMAppendBasicBlockInContext(ctx,zip_function,"zip_map.cond")',
    'zip_body:LLVMBasicBlockRef=LLVMAppendBasicBlockInContext(ctx,zip_function,"zip_map.body")',
    'zip_end:LLVMBasicBlockRef=LLVMAppendBasicBlockInContext(ctx,zip_function,"zip_map.end")',
    '_=LLVMBuildBr(builder,zip_cond)',
    'LLVMPositionBuilderAtEnd(builder,zip_cond)',
    'zip_at:LLVMValueRef=LLVMBuildLoad2(builder,zip_i64,zip_index,"zip_map.index")',
    'LLVMBuildCondBr(builder,LLVMBuildICmp(builder,36,zip_at,zip_total,"zip_map.has_more"),zip_body,zip_end)',
    'LLVMPositionBuilderAtEnd(builder,zip_body)',
    'zip_off1:mutabledarray[LLVMValueRef]=[zip_at]',
    'zip_off1_pointer:void&=(&zip_off1[0]).cast[void&]canUnsafe.PointerCast',
    'zip_a_slot:LLVMValueRef=build_entry_alloca(builder,zip_elem_llvm,"zip_map.a")',
    '_=LLVMBuildStore(builder,LLVMBuildLoad2(builder,zip_elem_llvm,LLVMBuildGEP2(builder,zip_elem_llvm,zip_src1_data,zip_off1_pointer,1,"zip_map.src1.ptr"),"zip_map.src1.elem"),zip_a_slot)',
    'zip_off2:mutabledarray[LLVMValueRef]=[zip_at]',
    'zip_off2_pointer:void&=(&zip_off2[0]).cast[void&]canUnsafe.PointerCast',
    'zip_b_slot:LLVMValueRef=build_entry_alloca(builder,zip_elem_llvm,"zip_map.b")',
    '_=LLVMBuildStore(builder,LLVMBuildLoad2(builder,zip_elem_llvm,LLVMBuildGEP2(builder,zip_elem_llvm,zip_src2_data,zip_off2_pointer,1,"zip_map.src2.ptr"),"zip_map.src2.elem"),zip_b_slot)',
    'zip_off3:mutabledarray[LLVMValueRef]=[zip_at]',
    'zip_off3_pointer:void&=(&zip_off3[0]).cast[void&]canUnsafe.PointerCast',
    '_=LLVMBuildStore(builder,zip_value,LLVMBuildGEP2(builder,zip_elem_llvm,zip_dst_data,zip_off3_pointer,1,"zip_map.dst.ptr"))',
    'LLVMBuildStore(builder,LLVMBuildAdd(builder,LLVMBuildLoad2(builder,zip_i64,zip_index,"zip_map.index.cur"),LLVMConstInt(zip_i64,1,0),"zip_map.index.next"),zip_index)',
    '_=LLVMBuildBr(builder,zip_cond)',
)
positions: list[int] = []
cursor = 0
for step in zip_steps:
    position = zip_map.find(step, cursor)
    positions.append(position)
    if position >= 0:
        cursor = position + len(step)
if any(position < 0 for position in positions):
    raise SystemExit("zip_map must normalize all counts and guard both sources before its loop and source GEPs")
if zip_map.count("emit_required_count_available_guard(zip_total,") != 2:
    raise SystemExit("zip_map must guard both source views against the destination count")

guard = compact(function_section(GUARDS.read_text(), "emit_required_count_available_guard"))
guard_steps = (
    'enough:LLVMValueRef=LLVMBuildICmp(builder,LLVMIntPredicate::UGE,available_count,required_count,"view.count.available")',
    '_=LLVMBuildCondBr(builder,enough,ok_block,fail_block)',
    'LLVMPositionBuilderAtEnd(builder,fail_block)',
    'emit_trap_unreachable(m,ctx,builder)',
    'LLVMPositionBuilderAtEnd(builder,ok_block)',
)
guard_positions = [guard.find(step) for step in guard_steps]
if any(position < 0 for position in guard_positions) or guard_positions != sorted(guard_positions):
    raise SystemExit("source extent guard must trap when available_count < required_count")

normalizer = compact(function_section(INTERNED_TYPES.read_text(), "darray_size_value_i64"))
if "returnLLVMBuildZExt(builder,value,size_type,name)ifLLVMGetIntTypeWidth(source_type)<64elsevalue" not in normalizer:
    raise SystemExit("zip_map view counts must be zero-extended before unsigned comparison")
if "UGE:i32=35" not in compact(LLVM_C.read_text() + LLVM_C.with_name("llvm_c_calls_emit.elisa").read_text()):
    raise SystemExit("zip_map count guard must bind UGE to LLVMIntPredicate's unsigned-greater-or-equal value")
runtime_size = compact(function_section(RUNTIME_DECL.read_text(), "runtime_size_llvm_type"))
if "returnLLVMInt32TypeInContext(ctx)iftarget_bits==32" not in runtime_size or \
        "returnLLVMInt64TypeInContext(ctx)" not in runtime_size:
    raise SystemExit("view lengths must use target-sized usize fields")
view_type = compact(function_section(LLVM_TYPES.read_text(), "llvm_type_of"))
if "view_fields:mutabledarray[LLVMTypeRef]=[LLVMPointerTypeInContext(ctx,0),runtime_size_llvm_type(ctx,structs.target.target_pointer_bits)]" not in view_type:
    raise SystemExit("DynArrayView count field must have the target usize width")
if "structDynArrayView:data:mutablevoid&?len:mutableusize" not in compact(read_runtime_split_source(COLLECTIONS)):
    raise SystemExit("source DynArrayView length must remain usize")

if declarations(POSITIVE) != POSITIVE_NAMES or declarations(NEGATIVE) != NEGATIVE_NAMES:
    raise SystemExit("zip_map bounds proof inventory changed")
positive_text = POSITIVE.read_text()
expected_positive = {
    "zip_index_is_inside_every_view": "def zip_index_is_inside_every_view(index:u64,destination_count:u64,source1_count:u64,source2_count:u64)->bool:\nrequires index<destination_count\nrequires destination_count<=source1_count and destination_count<=source2_count\nensure result==true\nreturn index<destination_count and index<source1_count and index<source2_count",
    "zip_loop_initial_index_is_within_destination": "def zip_loop_initial_index_is_within_destination(destination_count:u64)->bool:\nensure result==true\nreturn 0<=destination_count",
    "zip_loop_step_preserves_all_view_bounds": "def zip_loop_step_preserves_all_view_bounds(index:u64,destination_count:u64,source1_count:u64,source2_count:u64)->bool:\nrequires index<destination_count\nrequires destination_count<=source1_count and destination_count<=source2_count\nensure result==true\nreturn index+1<=destination_count and index+1<=source1_count and index+1<=source2_count",
}
for name, expected in expected_positive.items():
    if compact(function_section(positive_text, name)) != compact(expected):
        raise SystemExit(f"zip_map loop invariant theorem {name} changed")
negative_text = NEGATIVE.read_text()
expected_negative = "def false_claim_zip_loop_step_stays_strictly_below_destination(index:u64,destination_count:u64)->bool:\nrequires index<destination_count\nrequires index+1==destination_count\nensure result==true\nreturn index+1<destination_count"
if compact(function_section(negative_text, "false_claim_zip_loop_step_stays_strictly_below_destination")) != compact(expected_negative):
    raise SystemExit("zip_map loop-step negative control changed")
if 'include "./backend_zip_map_bounds.elisa"' not in NEGATIVE.read_text():
    raise SystemExit("negative controls no longer include the admitted zip_map bounds proof")

if args.source_only:
    print(json.dumps({"source_bound": True, "positive": len(POSITIVE_NAMES), "false_controls": len(NEGATIVE_NAMES)}))
    raise SystemExit(0)

product = require_current_product(BIN, PROVER)
if product.get("compile_mode") != "strict":
    raise SystemExit("zip_map bounds proof requires a strict proof build")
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
    SHARED_HELPERS / "proof_product_gate.py",
    SOURCE,
    GUARDS,
    INTERNED_TYPES,
    LLVM_TYPES,
    RUNTIME_DECL,
    LLVM_C,
    COLLECTIONS,
    POSITIVE,
    NEGATIVE,
    *source_include_closure([POSITIVE, NEGATIVE]),
]))
hashes_before = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}


def run(path: Path) -> tuple[int, dict]:
    process = subprocess.run([str(BIN), "--json", str(path)], capture_output=True, text=True, timeout=60)
    report = json.loads(process.stdout)
    assert report["summary"]["semantic_errors"] == 0, report.get("semantic_diagnostics")
    assert not report["trust"]["trusted_assumptions"]
    assert report["replay"]["gaps"] == 0
    assert report["replay"]["certificates"] == report["replay"]["replayed"]
    assert report["trust"]["kernel_replayed_certificates"] == report["replay"]["replayed"]
    return process.returncode, report


code, positive = run(POSITIVE)
assert code == 0 and positive["status"] == positive["verification_state"] == "proved"
assert positive["summary"]["declarations"] == len(POSITIVE_NAMES)
assert positive["summary"]["obligations"] == positive["summary"]["proven"]
assert not positive["findings"]
assert {row["name"] for row in positive["declaration_details"] if row.get("verified")} == POSITIVE_NAMES

code, negative = run(NEGATIVE)
assert code == 1 and negative["status"] == "failed"
assert negative["summary"]["declarations"] == len(POSITIVE_NAMES) + len(NEGATIVE_NAMES)
assert {row["name"] for row in negative["findings"]} == NEGATIVE_NAMES
assert all(row["kind"] == "ensure-unproven" and row["status"] in ("unknown", "disproved")
           for row in negative["findings"])
assert not NEGATIVE_NAMES & {row["name"] for row in negative["declaration_details"] if row.get("verified")}
assert hashes_before == {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}
assert require_current_product(BIN, PROVER) == product
print(json.dumps({
    "admitted": True,
    "scope": "zip_map source reads are bounded by the destination and each validated source count",
    "positive_obligations": positive["summary"]["proven"],
    "false_claims_refused": sorted(NEGATIVE_NAMES),
    "proof_revision": product["proof"].get("head"),
    "compiler_revision": product["compiler"].get("source_revision"),
    "source_sha256": hashes_before,
}, sort_keys=True))
