#!/usr/bin/env bash
# Behavioral smoke for the operator-operand checks — the type-inference engine's first
# real unlock. A logical `and`/`or` with a firm non-bool operand (parity with stage0's
# "logical operator requires bool operands"), and an arithmetic `+ - * / %` with a firm
# non-numeric operand (parity with stage0's "operator requires numeric operands"), are
# flagged. Sound subset: char arithmetic and unknown operands never fire; 0 FP across
# the frontend + stdlib.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
source "$REPO_ROOT/test/parity/shared/source_reports.sh"
fail() { echo "operator-operands smoke FAIL: $1" >&2; exit 1; }

# 1. int operand to a logical `and` MUST be flagged.
out=$(printf 'def f(n: i64, m: i64) -> bool:\n    return n and m\n' | "$RPT")
grep -q "logical operator requires bool operands" <<< "$out" || fail "int-to-and not flagged: $out"

# 2. string operand to `+` MUST be flagged as non-numeric.
out=$(printf 'def f(s: sview, n: i64) -> i64:\n    x: i64 = s + n\n    return x\n' | "$RPT")
grep -q "operator requires numeric operands" <<< "$out" || fail "string-to-plus not flagged: $out"

# 3. bool operands to `and` must NOT be flagged.
out=$(printf 'def f(a: bool, b: bool) -> bool:\n    return a and b\n' | "$RPT")
grep -q "requires bool operands" <<< "$out" && fail "false positive on bool-and: $out"

# 4. char arithmetic must NOT be flagged (char is numeric-adjacent).
out=$(printf 'def f(c: char) -> i64:\n    x: i64 = c - c\n    return x\n' | "$RPT")
grep -q "requires numeric operands" <<< "$out" && fail "false positive on char arithmetic: $out"

# 5. int arithmetic must NOT be flagged.
out=$(printf 'def f(n: i64) -> i64:\n    return n + n\n' | "$RPT")
grep -q "requires numeric operands" <<< "$out" && fail "false positive on int arithmetic: $out"

# 6. modulo is integral-only.
out=$(printf 'def f(value: f64) -> f64:\n    return value %% 2.0\n' | "$RPT")
grep -q "operator requires integral operands" <<< "$out" || fail "float modulo not flagged: $out"
out=$(printf 'def f(value: i64) -> i64:\n    return value %% 2\n' | "$RPT")
grep -q "operator requires integral operands" <<< "$out" && fail "false positive on integer modulo: $out"

# 7. positional containers require integral indexes.
# "got f64", not "got float": this assertion used to pin the FAMILY name, which is what
# stage1 printed and stage0 never did — the smoke was holding a divergence in place.
# Verified against the oracle on this exact program: stage0 prints "index must be
# integral, got f64".
out=$(printf 'def f(values: i32[4], idx: f64) -> i32:\n    return values[idx]\n' | "$RPT")
grep -q "index must be integral, got f64" <<< "$out" || fail "float array index not flagged: $out"
out=$(printf 'def f(values: i32[4], idx: i64) -> i32:\n    return values[idx]\n' | "$RPT")
grep -q "index must be integral" <<< "$out" && fail "false positive on integer array index: $out"
# darray is positional too and was silent here until the index walls were unified.
out=$(printf 'def f(values: darray[i32], idx: f64) -> i32:\n    return values[idx]\n' | "$RPT")
grep -q "index must be integral, got f64" <<< "$out" || fail "float darray index not flagged: $out"
out=$(printf 'def f(values: darray[i32], idx: sview) -> i32:\n    return values[idx]\n' | "$RPT")
grep -q "index must be numeric, got sview" <<< "$out" || fail "sview darray index not flagged: $out"
out=$(printf 'def f(values: darray[i32], idx: i64) -> i32:\n    return values[idx]\n' | "$RPT")
grep -qE "index must be (integral|numeric)" <<< "$out" && fail "false positive on integer darray index: $out"

# 8. An unknown target type cannot justify a nonnumeric-RHS error. A sibling module may own
# the target's field declaration, so per-file semantic scans must keep this case Unknown.
out=$(printf 'def append_unknown_field(target: MissingType&, name: sview) -> void:\n    target.names += name\n' | "$RPT")
grep -q "augmented assignment requires numeric operands" <<< "$out" && fail "unknown target was treated as a numeric scalar: $out"

# 9. literal-zero for-range strides are rejected, nonzero strides are valid.
out=$(printf 'def f() -> void:\n    for i in 0..<10..0:\n        pass\n' | "$RPT")
grep -q "for loop range step cannot be zero" <<< "$out" || fail "zero range step not flagged: $out"
out=$(printf 'def f() -> void:\n    for i in 0..<10..2:\n        pass\n' | "$RPT")
grep -q "for loop range step cannot be zero" <<< "$out" && fail "false positive on nonzero range step: $out"

# 10. Long left-associated expressions must be checked without exhausting the
# native stack. An undefined name at either end must still be visited.
deep_source="$(mktemp "${TMPDIR:-/tmp}/elisa-operator-depth.XXXXXX")"
trap 'rm -f "$deep_source"' EXIT
python3 - "$deep_source" <<'PY'
from pathlib import Path
import sys

terms = 768
expression = " + ".join(["x"] * terms)
Path(sys.argv[1]).write_text(
    "def f(x: i64) -> i64:\n"
    f"    return {expression}\n"
)
PY
out=$("$RPT" < "$deep_source")
grep -Fxq 'D 0' <<< "$out" || fail "valid deep expression rejected: $out"
for placement in first last; do
  python3 - "$deep_source" "$placement" <<'PY'
from pathlib import Path
import sys

terms = ["x"] * 768
terms[0 if sys.argv[2] == "first" else -1] = "missing"
Path(sys.argv[1]).write_text("def f(x: i64) -> i64:\n    return " + " + ".join(terms) + "\n")
PY
  out=$("$RPT" < "$deep_source")
  grep -q 'undefined identifier "missing"' <<< "$out" || fail "deep expression skipped its $placement operand: $out"
  if [[ "$placement" == first ]]; then
    # The undefined name is the only error: an operator over an invalid operand adds none.
    count=$(grep -c 'operator requires numeric operands' <<< "$out" || true)
    [[ "$count" -eq 0 ]] || fail "expected no operand diagnostics after the undefined name, got $count"
  fi
done
python3 - "$deep_source" <<'PY'
from pathlib import Path
import sys

Path(sys.argv[1]).write_text(
    'global mutable counter: i64 = 0\n'
    'def f() -> i64:\n    return counter + ' + ' + '.join(['1'] * 768) + '\n'
)
PY
out=$("$RPT" < "$deep_source")
grep -q 'mutable global read requires' <<< "$out" || fail "deep expression skipped a global read: $out"
python3 - "$deep_source" <<'PY'
from pathlib import Path
import sys

Path(sys.argv[1]).write_text(
    'def f(value: bool) -> bool:\n    return ' + ' and '.join(['value'] * 768) + '\n'
)
PY
out=$("$RPT" < "$deep_source")
grep -q 'nesting exceeds the safe semantic-analysis limit' <<< "$out" && fail "valid conjunction exceeded the authority walk limit: $out"
for placement in first middle last; do
  python3 - "$deep_source" "$placement" <<'PY'
from pathlib import Path
import sys

terms = ['value'] * 768
terms[{'first': 0, 'middle': 384, 'last': -1}[sys.argv[2]]] = 'flag'
Path(sys.argv[1]).write_text(
    'global mutable flag: bool = true\n'
    'def f(value: bool) -> bool:\n    return ' + ' and '.join(terms) + '\n'
)
PY
  out=$("$RPT" < "$deep_source")
  grep -q 'mutable global read requires' <<< "$out" || fail "deep conjunction skipped its $placement global read: $out"
  grep -q 'nesting exceeds the safe semantic-analysis limit' <<< "$out" && fail "deep conjunction exceeded the authority walk limit: $out"
done

# An indexed record field keeps its type when the next function reuses the name.
out=$("$RPT" <<'ELISA'
struct Partner:
    count: i64

def positive(counts: view[Partner]) -> bool can[Abort.Panic]:
    counts[0].count > 0

def scalar(counts: view[i64]) -> bool can[Abort.Panic]:
    counts[0] > 0
ELISA
) || fail "record ordering report failed: $out"
grep -q "comparison requires numeric operands" <<< "$out" && fail "parameter type leaked across functions: $out"

# 11. 0 FP across frontend + stdlib.
# Counted per line, not per sentence: the reporter analyses one file at a time, so every
# cross-module name is undefined and poisons its operand -- stage0 emits the same follow-on
# sentence on the same line. Only a sentence that is the ONLY diagnostic on its line lacks a
# poisoning diagnostic to explain it, and that is what a real false positive looks like.
t=$(source_report_sole_count 'requires bool operands|requires numeric operands|operator requires integral operands|index must be integral|range step cannot be zero|expression nesting exceeds the safe semantic-analysis limit')
[ "$t" -eq 0 ] || fail "$t standalone operator-operand false positives across frontend+stdlib"

echo "operator-operands smoke OK: flags invalid/deep operands, silent on valid operands, 0 FP across frontend+stdlib"
