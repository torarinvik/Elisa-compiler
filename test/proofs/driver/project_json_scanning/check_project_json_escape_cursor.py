"""Admit a source-bound, overflow-safe JSON string escape cursor step."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

SHARED_HELPERS = Path(__file__).resolve().parents[2] / "shared_helpers"
sys.path.insert(0, str(SHARED_HELPERS))
from proof_product_gate import require_current_product, source_include_closure


ROOT = Path(__file__).resolve().parents[4]
PROVER = Path(os.environ.get("ELISA_PROOF_ROOT", ROOT.parent / "elisa-proof")).resolve()
HERE = Path(__file__).resolve().parent
BIN = Path(os.environ.get("ELISA_PROOF_BIN", PROVER / "build/elisa-proof")).resolve(strict=True)
MANIFEST = BIN.with_name(BIN.name + ".manifest.json")
SOURCE = ROOT / "src/driver/project/project_json_parse.elisa"
PROJECT = ROOT / "src/driver/project/project.elisa"
DRIVER = ROOT / "src/driver/elisac.elisa"
POSITIVE = HERE / "project_json_escape_cursor.elisa"
NEGATIVE = HERE / "project_json_escape_cursor_rejected.elisa"

if not __debug__:
    raise SystemExit("run without Python -O")


def compact(text: str) -> str:
    return "".join(text.split())


def function_section(source: str, name: str) -> str:
    matches = list(re.finditer(rf"^[ \t]*def {re.escape(name)}\(", source, re.MULTILINE))
    if len(matches) != 1:
        raise SystemExit(f"expected exactly one function named {name}")
    match = matches[0]
    following = re.search(r"^[ \t]*def [A-Za-z_][A-Za-z0-9_]*\(", source[match.end():], re.MULTILINE)
    end = match.end() + following.start() if following else len(source)
    return source[match.start():end]


source = SOURCE.read_text()
skip_string = compact(function_section(source, "json_skip_string"))
while_pos = skip_string.find("whilecursor.position<data.count|cursor,data|:")
escape_pos = skip_string.find("ifbyte==92:", while_pos)
guard_pos = skip_string.find("ifdata.count-cursor.position<2.usize():", escape_pos)
advance_pos = skip_string.find("cursor.position<-cursor.position+2.usize()", guard_pos)
guard_body = skip_string[guard_pos:advance_pos] if guard_pos >= 0 and advance_pos >= 0 else ""
if min(while_pos, escape_pos, guard_pos, advance_pos) < 0 or \
        not (while_pos < escape_pos < guard_pos < advance_pos) or \
        "cursor.ok<-false" not in guard_body or "return" not in guard_body:
    raise SystemExit("JSON string skipping no longer checks two remaining bytes before advancing an escape")

if 'include "./project_json_parse.elisa"' not in PROJECT.read_text() or \
        'include "./project/project.elisa"' not in DRIVER.read_text():
    raise SystemExit("JSON string skipper is no longer included by the production compiler driver")

positive_names = {"json_escape_advance_is_within_data"}
negative_names = {"false_claim_truncated_escape_can_advance"}


def declaration_names(path: Path) -> set[str]:
    return set(re.findall(r"(?m)^def ([A-Za-z_][A-Za-z0-9_]*)\(", path.read_text()))


if declaration_names(POSITIVE) != positive_names:
    raise SystemExit("JSON escape cursor positive proof inventory changed")
if declaration_names(NEGATIVE) != negative_names or \
        'include "./project_json_escape_cursor.elisa"' not in NEGATIVE.read_text():
    raise SystemExit("JSON escape cursor negative control changed")

positive_shape = compact("""def json_escape_advance_is_within_data(total: usize, position: usize) -> bool:
requires position < total
requires 2.usize() <= total - position
ensure result == true
return position + 2.usize() <= total""")
if positive_shape not in compact(POSITIVE.read_text()):
    raise SystemExit("JSON escape cursor proof no longer establishes the guarded usize addition")
negative_shape = compact("""def false_claim_truncated_escape_can_advance(total: usize, position: usize) -> bool:
requires position < total
requires total - position == 1.usize()
ensure result == true
return position + 2.usize() <= total""")
if negative_shape not in compact(NEGATIVE.read_text()):
    raise SystemExit("JSON escape cursor negative control no longer challenges a one-byte remainder")

try:
    product = require_current_product(BIN, PROVER)
except (OSError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as error:
    raise SystemExit(f"proof-product provenance check failed: {error}") from error
if product.get("compile_mode") != "strict":
    raise SystemExit("JSON escape cursor proof requires a strict proof build")

compiler = product["compiler"]
stage1_product = Path(compiler["product"]["path"]).resolve(strict=True)
stage1_provenance = Path(str(stage1_product) + ".provenance.json").resolve(strict=True)
inputs = list(dict.fromkeys([
    BIN,
    MANIFEST,
    MANIFEST.with_name(MANIFEST.name + ".sha256"),
    PROVER / "ELISA_COMPILER_REV",
    stage1_product,
    stage1_provenance,
    Path(__file__),
    SHARED_HELPERS / "proof_product_gate.py",
    SOURCE,
    PROJECT,
    DRIVER,
    POSITIVE,
    NEGATIVE,
    *source_include_closure([POSITIVE, NEGATIVE]),
]))
hashes_before = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}


def run(path: Path) -> tuple[int, dict]:
    process = subprocess.run([str(BIN), "--json", str(path)], capture_output=True,
                             text=True, timeout=120)
    report = json.loads(process.stdout)
    assert report["summary"]["semantic_errors"] == 0, report.get("semantic_diagnostics")
    assert report["summary"]["semantic_diagnostics"] == 0, report.get("semantic_diagnostics")
    assert not report["trust"]["trusted_assumptions"]
    assert report["replay"]["gaps"] == 0
    assert report["replay"]["certificates"] == report["replay"]["replayed"] == report["summary"]["proven"]
    return process.returncode, report


code, positive = run(POSITIVE)
assert code == 0 and positive["status"] == positive["verification_state"] == "proved"
assert positive["summary"]["declarations"] == len(positive_names)
assert positive["summary"]["obligations"] == positive["summary"]["proven"]
assert not positive["findings"]
assert positive == run(POSITIVE)[1], "JSON escape cursor proof report changed across identical runs"

code, negative = run(NEGATIVE)
assert code == 1 and negative["status"] == "failed"
assert negative["summary"]["declarations"] == len(positive_names) + len(negative_names)
assert negative["summary"]["obligations"] == negative["summary"]["proven"] + len(negative_names)
assert {(finding["kind"], finding["name"]) for finding in negative["findings"]} == {
    ("ensure-unproven", name) for name in negative_names
}
assert hashes_before == {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}
assert require_current_product(BIN, PROVER) == product
print(json.dumps({
    "admitted": True,
    "scope": "guarded two-byte JSON string escape advances stay inside the input span",
    "positive_obligations": positive["summary"]["proven"],
    "false_claim_refused": sorted(negative_names),
    "proof_revision": product["proof"].get("head"),
    "compiler_revision": compiler.get("source_revision"),
    "source_sha256": hashes_before,
}, sort_keys=True))
