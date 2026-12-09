#!/usr/bin/env bash
# gate-reporter: none
# Parse-error MESSAGE parity (§5.2): stage0's parser test helpers emit every source they
# reject (ELISA_PARSER_PARITY_OUT, the same oracle parser_acceptance_diff.sh replays for
# accept/reject). For each rejected source this runs BOTH CLIs and compares the error
# lines as `LINE|message` (columns are §5.1's business and are ignored here). A case
# AGREES when the two sets are identical. RATCHETED: the agreeing count must not drop
# below test/fixtures/parse_error_messages.baseline; raise the baseline as cases close.
# Set ELISA_PARSE_ERROR_VERBOSE=1 to print every disagreeing case with both readings.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
STAGE0="${ELISACORE_BIN:-$ELISA_CORE/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
BASELINE="$REPO_ROOT/test/fixtures/parse_error_messages.baseline"
[[ -x "$STAGE0" ]] || { echo "parse_error_message_diff FAIL: no stage0 at $STAGE0" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "parse_error_message_diff FAILED: no stage1 at $STAGE1" >&2; exit 1; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT INT TERM HUP
(cd "$ELISA_CORE/compiler" && ELISA_PARSER_PARITY_OUT="$WORK/oracle.tsv" go test ./src/parser -count=1 >/dev/null)
# `path:LINE:COL-COL: msg`, `path:LINE:COL-ENDLINE:ENDCOL: msg` (a span that crosses lines)
# or `path:LINE: msg` -> `LINE|msg`; warnings and notes are not errors. The cross-line span
# has to be spelled out: a pattern that only allowed `COL-COL` silently DROPPED 7 of stage0's
# sentences, so those cases were scored against an empty stage0 reading.
readings() { { grep -E '^[^:]*:[0-9]+(:[0-9]+(-[0-9]+(:[0-9]+)?)?)?: ' "$1" || true; } | { grep -vE ': (warning|note): ' || true; } | sed -E 's#^[^:]*:([0-9]+)(:[0-9]+(-[0-9]+(:[0-9]+)?)?)?: #\1|#' | sort -u; }
# Compares the two compilers on case N: writes case_N.verdict (agree or differ), and for a
# disagreement case_N.report with both readings.
compare_case() {
    local case="$WORK/case_$1" source
    source="$(<"$case.source")"
    "$STAGE0" -emit obj -o "$case.s0.o" "$source" > "$case.s0.err" 2>&1 || true
    "$STAGE1" -emit obj -o "$case.s1.o" "$source" > "$case.s1.err" 2>&1 || true
    if [[ "$(readings "$case.s0.err")" == "$(readings "$case.s1.err")" ]]; then
        echo agree > "$case.verdict"
    else
        echo differ > "$case.verdict"
        { echo "--- $(<"$case.name")"; echo "stage0:"; readings "$case.s0.err" | sed 's/^/  /'
          echo "stage1:"; readings "$case.s1.err" | sed 's/^/  /'; } > "$case.report"
    fi
}
# Every rejected source is written out first, then compared on the check's share of the host's
# cores. A source lives in build/parse-error-cases under the hash of its text, the same path in
# every run, so the Stage0 answer cache, which keys an object compile by its source's path,
# answers it again; a case is numbered (oracle names carry `/` for subtests).
CASES="$REPO_ROOT/build/parse-error-cases"
mkdir -p "$CASES"
total="$(python3 - "$WORK/oracle.tsv" "$CASES" "$WORK" <<'WRITE_CASES'
import base64, hashlib, os, sys
oracle, cases, work = sys.argv[1:]
total = 0
for line in open(oracle, encoding="utf-8"):
    name, expected_errors, _, encoded = line.rstrip("\n").split("\t", 3)
    if int(expected_errors) <= 0:
        continue
    total += 1
    source = base64.b64decode(encoded)
    path = os.path.join(cases, hashlib.sha256(source).hexdigest() + ".elisa")
    if not os.path.exists(path):
        temporary = f"{path}.{os.getpid()}"
        with open(temporary, "wb") as written:
            written.write(source)
        os.replace(temporary, path)
    with open(os.path.join(work, f"case_{total}.name"), "w") as written:
        written.write(name + "\n")
    with open(os.path.join(work, f"case_{total}.source"), "w") as written:
        written.write(path)
print(total)
WRITE_CASES
)"
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
export WORK STAGE0 STAGE1
export -f readings compare_case
(( total == 0 )) || seq 1 "$total" | xargs -P "$(elisa_host_jobs)" -n 1 bash -c 'compare_case "$1"' compare_case
agree=0
for (( case_number = 1; case_number <= total; case_number++ )); do
    if [[ "$(<"$WORK/case_$case_number.verdict")" == agree ]]; then agree=$((agree + 1))
    elif [[ "${ELISA_PARSE_ERROR_VERBOSE:-0}" != 0 ]]; then cat "$WORK/case_$case_number.report"
    fi
done
baseline="$(tr -d '[:space:]' < "$BASELINE" 2>/dev/null || echo 0)"
echo "parse_error_message_diff: $total rejected sources, $agree agree line+message (ratchet >= $baseline)"
if [[ "$agree" -lt "$baseline" ]]; then echo "parse_error_message_diff FAILED: $agree agreeing is below the ratchet $baseline" >&2; exit 1; fi
[[ "$agree" -gt "$baseline" ]] && echo "  ratchet can be raised to $agree (edit $BASELINE)"
exit 0
