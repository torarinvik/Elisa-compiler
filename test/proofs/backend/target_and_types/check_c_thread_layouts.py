"""Admit the storage table of C's thread types that the analysis and the backend share."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

SHARED_HELPERS = Path(__file__).resolve().parents[2] / "shared_helpers"
sys.path.insert(0, str(SHARED_HELPERS))
from proof_product_gate import require_current_product, source_include_closure


ROOT = Path(__file__).resolve().parents[4]
PROVER = ROOT.parent / "elisa-proof"
HERE = Path(__file__).resolve().parent
BIN = Path(os.environ.get("ELISA_PROOF_BIN", PROVER / "build/elisa-proof")).resolve(strict=True)
MANIFEST = BIN.with_name(BIN.name + ".manifest.json")
MANIFEST_CHECKSUM = MANIFEST.with_name(MANIFEST.name + ".sha256")
COMPILER_PIN = PROVER / "ELISA_COMPILER_REV"
TABLE = ROOT / "src/semantic/infrastructure/c_thread_layouts.elisa"
POSITIVE = HERE / "c_thread_layouts.elisa"
NEGATIVE = HERE / "c_thread_layouts_rejected.elisa"

if not __debug__:
    raise SystemExit("run without Python -O")
if not MANIFEST.is_file():
    raise SystemExit(f"missing proof build manifest: {MANIFEST}")

positive_names = {
    "an_unknown_platform_has_no_storage",
    "another_type_has_no_storage",
    "a_mutex_has_the_size_of_its_platform",
    "a_once_flag_is_one_word_of_32_bits_on_linux",
}
negative_names = {
    "a_linux_mutex_cannot_have_the_size_of_apples",
    "an_unknown_platform_cannot_guess_a_size",
}
source_include = 'include "../../../../src/semantic/infrastructure/c_thread_layouts.elisa"'
if any(source_include not in path.read_text() for path in (POSITIVE, NEGATIVE)):
    raise SystemExit("the proofs must include the compiler's own table")

try:
    manifest = require_current_product(BIN, PROVER)
except (OSError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as error:
    raise SystemExit(f"proof product provenance check failed: {error}") from error
if manifest.get("compile_mode") != "strict":
    raise SystemExit("thread layout proof requires a strict proof build")


def run(path: Path) -> tuple[int, dict]:
    process = subprocess.run([str(BIN), "--json", str(path)], capture_output=True,
                             text=True, timeout=60)
    report = json.loads(process.stdout)
    assert report["summary"]["semantic_errors"] == 0, report.get("semantic_diagnostics")
    assert not report["trust"]["trusted_assumptions"]
    assert report["replay"]["gaps"] == 0
    assert report["replay"]["certificates"] == report["replay"]["replayed"] == report["summary"]["proven"]
    return process.returncode, report


inputs = [
    *source_include_closure([POSITIVE, NEGATIVE]),
    BIN, MANIFEST, MANIFEST_CHECKSUM, COMPILER_PIN, TABLE,
    Path(__file__), SHARED_HELPERS / "proof_product_gate.py", POSITIVE, NEGATIVE,
]
hashes_before = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}

code, positive = run(POSITIVE)
assert code == 0 and positive["status"] == positive["verification_state"] == "proved"
assert positive["summary"]["proven"] == positive["summary"]["obligations"]
assert not positive["findings"]
verified = {row["name"] for row in positive["declaration_details"] if row.get("verified")}
assert positive_names <= verified

code, negative = run(NEGATIVE)
assert code == 1 and negative["status"] == "failed"
assert {(finding["kind"], finding["name"]) for finding in negative["findings"]} == {
    ("ensure-unproven", name) for name in negative_names
}

assert require_current_product(BIN, PROVER) == manifest, "proof product changed during replay"
hashes_after = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}
assert hashes_before == hashes_after, "proof inputs changed during replay"
print(json.dumps({
    "admitted": True,
    "scope": "storage of C's thread types on each platform, and none where it is not known",
    "positive_obligations": positive["summary"]["proven"],
    "false_claims_rejected": sorted(negative_names),
    "proof_revision": manifest["proof"].get("head"),
    "compiler_revision": manifest["compiler"].get("source_revision"),
    "sources_sha256": hashes_before,
}, sort_keys=True))
