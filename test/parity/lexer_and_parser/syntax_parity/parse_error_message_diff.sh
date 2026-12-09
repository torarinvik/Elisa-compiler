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
CASES="$REPO_ROOT/build/parse-error-cases"
mkdir -p "$CASES"
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"

# Each rejected source is written once under CASES, named by its text, so Stage0's answer
# cache, which keys an object compile on its input path, finds it again on the next run. Both
# compilers then compile it on the host's jobs, as threads of one process; a Stage0 answer the
# cache holds is read in this process (tools/s0cache_in_process.py).
ORACLE="$WORK/oracle.tsv" CASES="$CASES" WORK="$WORK" STAGE0="$STAGE0" STAGE1="$STAGE1" BASELINE="$BASELINE" \
JOBS="$(elisa_host_jobs)" TOOLS="$REPO_ROOT/tools" python3 - <<'PYEOF'
import base64, hashlib, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

ORACLE, CASES, WORK = os.environ["ORACLE"], os.environ["CASES"], os.environ["WORK"]
STAGE0, STAGE1, BASELINE = os.environ["STAGE0"], os.environ["STAGE1"], os.environ["BASELINE"]
sys.path.insert(0, os.environ["TOOLS"])
import s0cache_in_process
STAGE0_IN_PROCESS = s0cache_in_process.serves(STAGE0)
if STAGE0_IN_PROCESS:
    s0cache_in_process.cache_module()

# `path:LINE:COL-COL: msg`, `path:LINE:COL-ENDLINE:ENDCOL: msg` (a span that crosses lines)
# or `path:LINE: msg` -> `LINE|msg`; warnings and notes are not errors. The cross-line span
# has to be spelled out: a pattern that only allowed `COL-COL` silently DROPPED 7 of stage0's
# sentences, so those cases were scored against an empty stage0 reading.
POSITION = re.compile(rb"^[^:]*:([0-9]+)(:[0-9]+(-[0-9]+(:[0-9]+)?)?)?: ")
NOT_ERROR = re.compile(rb": (warning|note): ")


def readings(output):
    """The error lines of one compile's output as sorted, distinct `LINE|message` lines."""
    found = set()
    for line in output.split(b"\n"):
        match = POSITION.match(line)
        if match and not NOT_ERROR.search(line):
            found.add(match.group(1) + b"|" + line[match.end():])
    return sorted(found)


def compiled(command, argv):
    """stdout and stderr of COMMAND ARGV, as one stream."""
    if command == STAGE0 and STAGE0_IN_PROCESS:
        stored = s0cache_in_process.answer(argv)
        if stored is not None:
            return stored[1] + stored[2]
    return subprocess.run([command, *argv], stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout


def compare(case):
    """None when both compilers read case NUMBER's source alike, else the report of both readings."""
    number, name, source = case
    stage0 = readings(compiled(STAGE0, ["-emit", "obj", "-o", os.path.join(WORK, f"case_{number}.s0.o"), source]))
    stage1 = readings(compiled(STAGE1, ["-emit", "obj", "-o", os.path.join(WORK, f"case_{number}.s1.o"), source]))
    if stage0 == stage1:
        return None
    shown = lambda lines: "".join("  " + line.decode("utf-8", "replace") + "\n" for line in lines)
    return f"--- {name}\nstage0:\n{shown(stage0)}stage1:\n{shown(stage1)}"


cases = []
for line in open(ORACLE, encoding="utf-8"):
    name, expected_errors, _, encoded = line.rstrip("\n").split("\t", 3)
    if int(expected_errors) <= 0:
        continue
    source = base64.b64decode(encoded)
    path = os.path.join(CASES, hashlib.sha256(source).hexdigest() + ".elisa")
    if not os.path.exists(path):
        temporary = f"{path}.{os.getpid()}"
        with open(temporary, "wb") as written:
            written.write(source)
        os.replace(temporary, path)
    cases.append((len(cases) + 1, name, path))
with ThreadPoolExecutor(max_workers=max(1, int(os.environ["JOBS"]))) as pool:
    reports = list(pool.map(compare, cases))
agree = reports.count(None)
if os.environ.get("ELISA_PARSE_ERROR_VERBOSE", "0") != "0":
    sys.stdout.write("".join(report for report in reports if report is not None))
try:
    baseline = int("".join(open(BASELINE).read().split()) or "0")
except OSError:
    baseline = 0
print(f"parse_error_message_diff: {len(cases)} rejected sources, {agree} agree line+message (ratchet >= {baseline})")
if agree < baseline:
    print(f"parse_error_message_diff FAILED: {agree} agreeing is below the ratchet {baseline}", file=sys.stderr)
    sys.exit(1)
if agree > baseline:
    print(f"  ratchet can be raised to {agree} (edit {BASELINE})")
PYEOF
