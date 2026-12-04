"""Replay boundary proofs for the production integer-literal decoder."""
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
POSITIVE = HERE / "parser_integer_literal_boundaries.elisa"
NEGATIVE = HERE / "parser_integer_literal_boundaries_rejected.elisa"
IMPLEMENTATION = ROOT / "src/parser/expressions/parser_integer_literal.elisa"
PARSER = ROOT / "src/parser/expressions/parser_expr.elisa"
COMPILER_PIN = PROVER / "ELISA_COMPILER_REV"

if not __debug__:
    raise SystemExit("run without Python -O")
if not MANIFEST.is_file():
    raise SystemExit(f"missing proof build manifest: {MANIFEST}")

source = IMPLEMENTATION.read_text()
parser_source = PARSER.read_text()
positive_text = POSITIVE.read_text()
negative_text = NEGATIVE.read_text()
if "def parse_int_literal_value(text: sview) -> i64:" not in source:
    raise AssertionError("production integer-literal decoder changed")
reference_from = source.split("ghost def parse_int_literal_reference_from(", 1)[1].split("ghost def parse_int_literal_reference(", 1)[0]
reference = source.split("ghost def parse_int_literal_reference(", 1)[1].split("def parse_int_literal_value(", 1)[0]
step = source.split("def parse_int_literal_step(", 1)[1].split("def parse_int_literal_value(", 1)[0]
decoder = source.split("def parse_int_literal_value(", 1)[1]
for fragment in (
        "requires index < text.len",
        "requires text[index].u8() == 95 or",
        "-> u64:",
        "ensure parse_int_literal_reference_from(text, index, is_hex, value) == parse_int_literal_reference_from(text, index + 1, is_hex, result)",
        "next_value: u64 = maximum if value > (maximum - digit.u64()) / base else value * base + digit.u64()",
):
    if fragment not in step:
        raise AssertionError(f"production one-byte parser step lost its progress/refinement contract: {fragment}")
for fragment in (
        "requires index <= text.len",
        "decreases text.len - index",
        "return 0 if not ((byte >= 48 and byte <= 57) or (is_hex and byte >= 97 and byte <= 102) or (is_hex and byte >= 65 and byte <= 70))",
        "next_value: u64 = maximum if value > (maximum - digit.u64()) / base else value * base + digit.u64()",
):
    if fragment not in reference_from:
        raise AssertionError(f"recursive literal reference lost its proof-checked fold step: {fragment}")
if "return parse_int_literal_reference_from(text, 2, true, 0).i64() if n >= 2 and text[0] == 48 and (text[1] == 120 or text[1] == 88)" not in reference or \
        "return parse_int_literal_reference_from(text, 0, false, 0).i64()" not in reference:
    raise AssertionError("recursive literal reference no longer proves its radix prefix is within the text span")
for fragment in (
        "ensure result == parse_int_literal_reference(text)",
        "assert start_index <= n",
        "for index in start_index..<n |result, text, is_hex, n, start_index|:",
        "invariant index >= start_index",
        "invariant index <= n",
        "invariant parse_int_literal_reference_from(text, index, is_hex, result) == parse_int_literal_reference_from(text, start_index, is_hex, 0)",
        "assert result.i64() == parse_int_literal_reference(text)",
):
    if fragment not in decoder:
        raise AssertionError(f"production integer parser lost its source-level refinement: {fragment}")
if 'include "../../../../src/parser/expressions/parser_integer_literal.elisa"' not in positive_text:
    raise AssertionError("positive proof no longer includes the production decoder")
if 'include "../../../../src/parser/expressions/parser_integer_literal.elisa"' not in negative_text:
    raise AssertionError("negative proof no longer includes the production decoder")
if "return parse_int_literal_value(text)" not in positive_text + negative_text:
    raise AssertionError("proof projection no longer delegates to the production decoder")
if "return parse_int_literal_reference(text)" not in positive_text:
    raise AssertionError("universal proof no longer exposes the recursive reference fold")
if 'include "./parser_integer_literal.elisa"' not in parser_source:
    raise AssertionError("production parser no longer includes the decoder")
if ("value * base + digit.u64()" not in step or
        "maximum if value > (maximum - digit.u64()) / base" not in step or
        "base: u64 = 16 if is_hex else 10" not in step):
    raise AssertionError("production decoder accumulation or overflow guard changed")
for fragment in (
    "(is_hex and byte >= 97 and byte <= 102)",
    "(is_hex and byte >= 65 and byte <= 70)",
    "(byte - 97 + 10).i64()",
    "(byte - 65 + 10).i64()",
):
    if fragment not in reference_from:
        raise AssertionError(f"production hexadecimal decoder lost a digit class or mapping: {fragment}")
for fragment in (
    "(byte - 97 + 10).i64()",
    "(byte - 65 + 10).i64()",
):
    if fragment not in step:
        raise AssertionError(f"production hexadecimal step lost a digit mapping: {fragment}")

theorems = {
    "production_integer_decoder_matches_recursive_reference_for_every_text",
    "decimal_i64_max_is_preserved",
    "decimal_above_i64_max_reinterprets_as_i64_min",
    "hexadecimal_u64_max_reinterprets_as_i64_minus_one",
    "hexadecimal_u64_overflow_saturates_to_i64_minus_one",
    "decimal_u64_overflow_saturates_to_i64_minus_one",
    "hexadecimal_separators_preserve_the_value",
    "every_single_ascii_decimal_digit_decodes_exactly",
    "every_two_ascii_decimal_digits_decode_exactly",
    "every_three_ascii_decimal_digits_decode_exactly",
    "every_two_ascii_hex_digits_decode_exactly",
    "every_hex_decimal_digit_decodes_exactly",
    "every_lowercase_hex_letter_decodes_exactly",
    "every_uppercase_hex_letter_decodes_exactly",
    "proof_saturated_suffix_from",
}
for name in theorems:
    if f"def {name}(" not in positive_text:
        raise AssertionError(f"positive boundary proof missing: {name}")
saturation_lemma = positive_text.split("ghost def proof_saturated_suffix_from(", 1)[1].split("\n\n", 1)[0]
for fragment in (
    "requires index <= text.len",
    "requires (forall suffix_index in index..<text.len:",
    "decreases text.len - index",
    "ensure parse_int_literal_reference_from(text, index, is_hex, 18446744073709551615u64) == 18446744073709551615u64",
    "return proof_saturated_suffix_from(text, index + 1, is_hex) if byte == 95",
    "assert maximum > (maximum - digit.u64()) / base",
):
    if fragment not in saturation_lemma:
        raise AssertionError(f"saturation theorem lost its universal suffix induction: {fragment}")
if "decimal_u64_overflow_saturates_to_i64_minus_one" not in positive_text or \
        "decimal_u64_overflow_wraps_to_zero" not in negative_text:
    raise AssertionError("decimal u64 saturation lacks its positive theorem or false wraparound control")
hex_digit_spec = positive_text.split("def proof_hex_digit_value(", 1)[1].split("\ndef ", 1)[0]
for fragment in ("byte - 48", "byte - 87", "byte - 55"):
    if fragment not in hex_digit_spec:
        raise AssertionError(f"independent hexadecimal digit specification lost mapping: {fragment}")
if "ensure result == ((byte - 48).i64() if byte >= 48 and byte <= 57 else (byte - 87).i64() if byte >= 97 and byte <= 102 else (byte - 55).i64())" not in hex_digit_spec:
    raise AssertionError("independent hexadecimal digit mapping no longer has its exact contract")
hex_pair = positive_text.split("def every_two_ascii_hex_digits_decode_exactly(", 1)[1].split("\ndef ", 1)[0]
for fragment in ("text[2]", "text[3]", "* 16", "proof_hex_digit_value"):
    if fragment not in hex_pair:
        raise AssertionError(f"universal two-digit hex proof lost a byte or radix case: {fragment}")
hex_pair_requires = hex_pair.split("requires ", 1)[1].split("\n", 1)[0]
for fragment in (
    "text.len == 4",
    "text[0] == 48",
    "text[1] == 120 or text[1] == 88",
):
    if fragment not in hex_pair_requires:
        raise AssertionError(f"universal two-digit hex precondition omits its literal prefix: {fragment}")
for index in (2, 3):
    for fragment in (
        f"text[{index}] >= 48 and text[{index}] <= 57",
        f"text[{index}] >= 97 and text[{index}] <= 102",
        f"text[{index}] >= 65 and text[{index}] <= 70",
    ):
        if fragment not in hex_pair_requires:
            raise AssertionError(f"universal two-digit hex precondition omits a digit class: {fragment}")
if "ensure Parser::proof_decode_integer_literal_boundary(text) == (proof_hex_digit_value(text[2]) * 16 + proof_hex_digit_value(text[3]))" not in hex_pair:
    raise AssertionError("universal two-digit hex theorem no longer states the exact radix-16 result")

try:
    product_manifest = require_current_product(BIN, PROVER)
except (OSError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as error:
    raise SystemExit(f"proof product provenance check failed: {error}") from error
if product_manifest.get("compile_mode") != "strict":
    raise SystemExit("integer-literal boundary proof requires a strict proof build")

stage1_product = Path(product_manifest["compiler"]["product"]["path"]).resolve(strict=True)
stage1_provenance = Path(str(stage1_product) + ".provenance.json").resolve(strict=True)
INPUTS = [*source_include_closure([POSITIVE, NEGATIVE]), BIN, MANIFEST, MANIFEST_CHECKSUM, COMPILER_PIN, stage1_product,
          stage1_provenance, Path(__file__), SHARED_HELPERS / "proof_product_gate.py",
          POSITIVE, NEGATIVE, IMPLEMENTATION, PARSER]
hashes_before = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in INPUTS}


def run(path: Path) -> tuple[int, dict]:
    process = subprocess.run([str(BIN), "--json", str(path)], capture_output=True,
                             text=True, timeout=60)
    report = json.loads(process.stdout)
    assert report["summary"]["semantic_errors"] == 0, report.get("semantic_diagnostics")
    assert not report["trust"]["trusted_assumptions"]
    assert report["replay"]["gaps"] == 0
    assert report["replay"]["certificates"] == report["replay"]["replayed"] == report["summary"]["proven"]
    return process.returncode, report


code, positive = run(POSITIVE)
assert code == 0 and positive["status"] == positive["verification_state"] == "proved"
assert positive["summary"]["proven"] == positive["summary"]["obligations"]
assert not positive["findings"]
assert positive == run(POSITIVE)[1], "proof report changed across identical runs"
verified = {row["name"] for row in positive["declaration_details"] if row.get("verified")}
assert theorems <= verified
assert "parse_int_literal_value" in verified

code, negative = run(NEGATIVE)
assert code == 1 and negative["status"] == negative["verification_state"] == "failed"
assert negative["summary"]["proven"] + 8 == negative["summary"]["obligations"]
assert [(finding["kind"], finding["name"]) for finding in negative["findings"]] == [
    ("ensure-unproven", "hexadecimal_u64_max_is_signed_i64_max"),
    ("ensure-unproven", "decimal_above_i64_max_remains_i64_max"),
    ("ensure-unproven", "decimal_u64_overflow_wraps_to_zero"),
    ("ensure-unproven", "ascii_zero_decodes_as_one"),
    ("ensure-unproven", "hexadecimal_lowercase_a_decodes_as_eleven"),
    ("ensure-unproven", "decimal_zero_pair_decodes_as_one"),
    ("ensure-unproven", "decimal_zero_triplet_decodes_as_one"),
    ("ensure-unproven", "hexadecimal_zero_pair_decodes_as_one"),
]
hex_false_claim = negative_text.split("def hexadecimal_zero_pair_decodes_as_one(", 1)[1].split("\ndef ", 1)[0]
if "ensure Parser::proof_decode_integer_literal_boundary(text) == 1" not in hex_false_claim:
    raise AssertionError("hexadecimal two-digit negative control no longer claims the known false result")

assert hashes_before == {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in INPUTS}
assert require_current_product(BIN, PROVER) == product_manifest, "proof product provenance changed during replay"
print(json.dumps({"admitted": True, "scope": "all-input production-loop refinement to a recursive saturating fold, universal one-, two-, and three-digit decimal decoding, two-digit hexadecimal decoding, signed boundaries, and saturation",
                  "positive_obligations": positive["summary"]["proven"],
                  "false_claims_rejected": ["hexadecimal_u64_max_is_signed_i64_max",
                                            "decimal_above_i64_max_remains_i64_max",
                                            "decimal_u64_overflow_wraps_to_zero",
                                            "ascii_zero_decodes_as_one",
                                            "hexadecimal_lowercase_a_decodes_as_eleven",
                                            "decimal_zero_pair_decodes_as_one",
                                            "decimal_zero_triplet_decodes_as_one",
                                            "hexadecimal_zero_pair_decodes_as_one"],
                  "proof_binary_sha256": hashlib.sha256(BIN.read_bytes()).hexdigest(),
                  "proof_revision": product_manifest["proof"].get("head"),
                  "compiler_revision": product_manifest["compiler"].get("source_revision"),
                  "sources_sha256": hashes_before}, sort_keys=True))
