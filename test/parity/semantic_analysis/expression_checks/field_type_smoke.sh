#!/usr/bin/env bash
# Behavioral smoke for field-access typing — the type-inference engine's batch-3 unlock.
# `obj.field` now infers the field's declared type (via the struct-field registry), so the
# existing condition / operator-operand checks fire through a struct field. A struct int
# field used as an if-condition or a logical operand is flagged; a bool field is silent;
# 0 FP across the frontend + stdlib.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
source "$REPO_ROOT/test/parity/shared/source_reports.sh"
fail() { echo "field-type smoke FAIL: $1" >&2; exit 1; }

# 1. a struct int field used as an if-condition MUST flag NonBoolCondition.
out=$(printf 'struct Point:\n    x: i64\n    y: i64\n\ndef f(p: Point) -> i64:\n    if p.x:\n        return 1\n    return 0\n' | "$RPT")
grep -q "if condition must be bool, got i64" <<< "$out" || fail "int field-as-condition not flagged: $out"

# 2. a struct int field as a logical operand MUST flag NonBoolOperand.
out=$(printf 'struct Point:\n    x: i64\n\ndef f(p: Point) -> bool:\n    return p.x and p.x\n' | "$RPT")
grep -q "logical operator requires bool operands" <<< "$out" || fail "int field-as-operand not flagged: $out"

# 3. a bool field used as a condition must NOT be flagged.
out=$(printf 'struct Flags:\n    on: bool\n\ndef f(fl: Flags) -> i64:\n    if fl.on:\n        return 1\n    return 0\n' | "$RPT")
grep -q "condition must be bool" <<< "$out" && fail "false positive on bool field condition: $out"

# 4. 0 FP across frontend + stdlib.
# Counted per line, not per sentence: the reporter analyses one file at a time, so every
# cross-module name is undefined and poisons its operand -- stage0 emits the same follow-on
# sentence on the same line. Only a sentence that is the ONLY diagnostic on its line lacks a
# poisoning diagnostic to explain it, and that is what a real false positive looks like.
t=$(source_report_sole_count 'must be bool|requires bool operands|requires numeric operands')
[ "$t" -eq 0 ] || fail "$t standalone type-check false positives across frontend+stdlib"

echo "field-type smoke OK: obj.field typed, feeds condition/operand checks, silent on bool field, 0 FP across frontend+stdlib"
