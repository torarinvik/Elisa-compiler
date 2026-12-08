#!/usr/bin/env bash
# Differentially replay every source exercised through stage0's parser test
# helpers and require stage1 to make the same accept/reject decision.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# The Stage0 tree is ELISA_CORE, else the checkout that holds ELISACORE_BIN
# (<core>/compiler/bin/elisac), else the Elisa-core checkout beside this repository.
if [[ -z "${ELISA_CORE:-}" && -n "${ELISACORE_BIN:-}" && -x "$ELISACORE_BIN" ]]; then
    ELISA_CORE="$(cd -- "$(dirname -- "$ELISACORE_BIN")/../.." && pwd)"
fi
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
ORACLE_DIR="$ELISA_CORE/compiler"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ORACLE="$WORK/oracle.tsv"
MISMATCHES="$WORK/mismatches.tsv"

export ELISA_CORE
export REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

(cd "$ORACLE_DIR" && ELISA_PARSER_PARITY_OUT="$ORACLE" go test ./src/parser -count=1 >/dev/null)
case_count="$(wc -l < "$ORACLE" | tr -d ' ')"
[[ "$case_count" -gt 0 ]] || {
    echo "parser acceptance diff FAILED: stage0 emitted no oracle cases" >&2
    exit 1
}

# Compares case N: whether Stage0's parser rejected it against whether Stage1's parse reporter
# finds an error. A disagreement writes case_N.mismatch, the oracle row with Stage1's count.
classify_case() {
    local case="$WORK/case_$1" name expected_errors notices encoded actual_errors
    IFS=$'\t' read -r name expected_errors notices encoded < "$case.row"
    actual_errors="$("$RPT" < "$case.elisa" | awk '$1 == "P" && v == "" { v = $2 } END { print v }')"
    [[ -n "$actual_errors" ]] || actual_errors=999999
    if (( (expected_errors > 0) != (actual_errors > 0) )); then
        printf '%s\t%s\t%s\t%s\n' "$name" "$expected_errors" "$actual_errors" "$encoded" > "$case.mismatch"
    fi
}
# Every case is written out first, its oracle row and its decoded source, then the cases are
# compared on the check's share of the host's cores.
python3 - "$ORACLE" "$WORK" <<'WRITE_CASES'
import base64, os, sys
oracle, work = sys.argv[1:]
for number, row in enumerate(open(oracle, encoding="utf-8"), start=1):
    encoded = row.rstrip("\n").split("\t", 3)[3]
    with open(os.path.join(work, f"case_{number}.row"), "w", encoding="utf-8") as written:
        written.write(row)
    with open(os.path.join(work, f"case_{number}.elisa"), "wb") as written:
        written.write(base64.b64decode(encoded))
WRITE_CASES
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
export WORK RPT
export -f classify_case
seq 1 "$case_count" | xargs -P "$(elisa_host_jobs)" -n 1 bash -c 'classify_case "$1"' classify_case
for (( case_number = 1; case_number <= case_count; case_number++ )); do
    [[ -f "$WORK/case_$case_number.mismatch" ]] && cat "$WORK/case_$case_number.mismatch" >> "$MISMATCHES"
done

mismatch_count=0
[[ -f "$MISMATCHES" ]] && mismatch_count="$(wc -l < "$MISMATCHES" | tr -d ' ')"
if [[ "$mismatch_count" -ne 0 ]]; then
    echo "parser acceptance diff FAILED: $mismatch_count/$case_count stage0 cases disagree" >&2
    cut -f1-3 "$MISMATCHES" >&2
    exit 1
fi

echo "parser acceptance diff OK: $case_count/$case_count stage0 cases agree" >&2
