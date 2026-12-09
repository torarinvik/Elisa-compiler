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

# Each oracle row is: test name, Stage0's error count, its notices and the base64 source. A
# case agrees when Stage0 rejected it exactly when Stage1's parse reporter finds an error. The
# cases run on the host's jobs, as threads of one process with one reporter process each, and
# mismatches keep oracle order.
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
RPT="$RPT" ORACLE="$ORACLE" JOBS="$(elisa_host_jobs)" python3 - <<'PYEOF'
import base64, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

REPORTER, ORACLE, JOBS = os.environ["RPT"], os.environ["ORACLE"], max(1, int(os.environ["JOBS"]))
NOT_FOUND = 999999
BLANKS = re.compile(rb"[ \t]+")


def parse_errors(report):
    """The count on the report's first `P` line, as `awk '$1 == "P"'` reads it."""
    for line in report.split(b"\n"):
        fields = BLANKS.split(line.strip(b" \t"))
        if fields[0] == b"P" and len(fields) > 1 and fields[1]:
            return int(fields[1]) if fields[1].isdigit() else 0
    return NOT_FOUND


def mismatch(row):
    """The mismatch line for one oracle row, or None when Stage1 agrees."""
    name, expected_errors, _, encoded = row
    report = subprocess.run([REPORTER], input=base64.b64decode(encoded), stdout=subprocess.PIPE).stdout
    actual_errors = parse_errors(report)
    if (int(expected_errors) > 0) != (actual_errors > 0):
        return "\t".join((name, expected_errors, str(actual_errors), encoded))
    return None


with open(ORACLE, encoding="utf-8", newline="\n") as oracle:
    rows = [line[:-1].split("\t", 3) for line in oracle if line.endswith("\n")]
with ThreadPoolExecutor(max_workers=JOBS) as pool:
    mismatches = [line for line in pool.map(mismatch, rows) if line is not None]
if mismatches:
    print(f"parser acceptance diff FAILED: {len(mismatches)}/{len(rows)} stage0 cases disagree", file=sys.stderr)
    for line in mismatches:
        print("\t".join(line.split("\t")[:3]), file=sys.stderr)
    sys.exit(1)
print(f"parser acceptance diff OK: {len(rows)}/{len(rows)} stage0 cases agree", file=sys.stderr)
PYEOF
