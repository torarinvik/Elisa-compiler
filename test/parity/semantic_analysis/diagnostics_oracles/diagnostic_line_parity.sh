#!/usr/bin/env bash
# Diagnostic LINE parity. diagnostics_diff compares MESSAGES with the location prefix
# stripped and as a SET, so two things pass it byte-for-byte: a stage1 diagnostic that
# names the right rule at the wrong LINE, and a message stage1 emits fewer times than
# stage0 when at least one copy survives. diagnostic_columns_smoke.sh owns the column
# span; this gate owns the line and the count.
#
# HOW IT SCORES. Per fixture, per distinct message, the two compilers' LINE MULTISETS are
# compared. A stage0 row that stage1 does not match is a defect — but only for messages
# stage1 emits SOMEWHERE in that fixture: a sentence stage1 never produces is
# diagnostics_diff's business, and counting it here would make one gap fail two gates with
# two different numbers. stage1 may say MORE than stage0 (it has supplemental
# diagnostics), so extra rows are not defects.
#
# WANTED_ELSEWHERE lists the rows where both compilers refuse the line, each in a sentence of
# its own. Such a row is held to that: Stage1 must still refuse the line in the sentence named,
# and an entry that no longer applies fails the check until it is removed.
#
# RATCHETED DOWNWARD: the defect count must not exceed
# test/fixtures/diagnostic_line_parity.baseline. Lower it as cases close; never raise it.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
FIXTURES="${DIAGNOSTIC_DIFF_FIXTURES:-$REPO_ROOT/test/fixtures/diagnostics}"
BASELINE="$REPO_ROOT/test/fixtures/diagnostic_line_parity.baseline"

source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

ELISACORE_BIN="$ELISACORE_BIN" \
ELISA_PARSE_REPORT="${ELISA_PARSE_REPORT:-$REPO_ROOT/build/parse_report}" \
LINE_PARITY_FIXTURES="$FIXTURES" LINE_PARITY_BASELINE="$BASELINE" \
STAGE1_BIN="$STAGE1_BIN" LINE_PARITY_TOOLS="$REPO_ROOT/tools" \
ELISA_REPORT_PHYSICAL_LINES=1 \
python3 - <<'PYEOF'
import os, re, subprocess, sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

STAGE0 = os.environ["ELISACORE_BIN"]
REPORT = os.environ["ELISA_PARSE_REPORT"]
FIXTURES = os.environ["LINE_PARITY_FIXTURES"]
BASELINE = os.environ["LINE_PARITY_BASELINE"]
VERBOSE = os.environ.get("ELISA_LINE_PARITY_VERBOSE", "1") != "0"

# `path:LINE:COL[-COL[:LINE]]: message`, and the `path:LINE: message` short form.
STAGE0_ROW = re.compile(r"^[^:]*:(\d+)(?::\d+(?:-\d+(?::\d+)?)?)?: (.*)$")
STAGE1_ROW = re.compile(r"^  L(\d+) (.*)$")

# Through the Stage0 answer cache, a stored answer is read in this process: starting the
# cache's command for each of a thousand fixtures cost more than the comparison.
sys.path.insert(0, os.environ["LINE_PARITY_TOOLS"])
import s0cache_in_process
STAGE0_IN_PROCESS = s0cache_in_process.serves(STAGE0)
if STAGE0_IN_PROCESS:
    s0cache_in_process.cache_module()

def stage0_stderr(path):
    """Stage0's stderr for `-emit semantic PATH`: the cache's stored answer, else Stage0 run."""
    stored = s0cache_in_process.answer(["-emit", "semantic", path]) if STAGE0_IN_PROCESS else None
    if stored is not None:
        return stored[2]
    return subprocess.run([STAGE0, "-emit", "semantic", path],
                          stdout=subprocess.DEVNULL, stderr=subprocess.PIPE).stderr

def stage0_rows(path):
    rows = Counter()
    for raw in stage0_stderr(path).decode("utf-8", "replace").splitlines():
        match = STAGE0_ROW.match(raw)
        if not match:
            continue
        message = match.group(2)
        # Warnings and notes are not errors, and stage1's reporter does not carry them.
        if message.startswith("warning: ") or message.startswith("note: "):
            continue
        rows[(int(match.group(1)), message)] += 1
    return rows

STAGE1_BIN = os.environ["STAGE1_BIN"]
DRIVER_ROW = re.compile(r"^.*\.elisa:(\d+)(?::\d+(?:-\d+(?::\d+)?)?)?: (.*)$")

# A fixture that includes a file (a concurrency fixture includes the runtime through `std:`)
# is checked by the driver, which reads includes; parse_report reads one file on stdin.
def stage1_driver_rows(path):
    proc = subprocess.run([STAGE1_BIN, "-emit", "check", path],
                          stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    rows = Counter()
    suffix = "/" + os.path.basename(path) + ":"
    for raw in proc.stderr.decode("utf-8", "replace").splitlines():
        match = DRIVER_ROW.match(raw)
        if match and suffix in raw and not match.group(2).startswith(("warning: ", "note: ")):
            rows[(int(match.group(1)), match.group(2))] += 1
    return rows

def stage1_rows(path):
    with open(path, "rb") as handle:
        if any(line.startswith(b"include ") for line in handle):
            return stage1_driver_rows(path)
    with open(path, "rb") as handle:
        proc = subprocess.run([REPORT], stdin=handle,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    rows, in_diagnostics = Counter(), False
    for raw in proc.stdout.decode("utf-8", "replace").splitlines():
        if re.match(r"^D \d+$", raw):
            in_diagnostics = True
            continue
        if not in_diagnostics:
            continue
        match = STAGE1_ROW.match(raw)
        if match:
            rows[(int(match.group(1)), match.group(2))] += 1
    return rows

# (fixture, line, how Stage0's message begins): how Stage1's message begins on that line, or the
# line it is on instead and how it begins there.
WANTED_ELSEWHERE = {
    # The region ends with the block around the loop. Stage1 names that block, as it does for
    # every return of a value that a loop or a test took out of it.
    ("matched_storage_returns.pos.elisa", 52, "cannot return value: region dependency facts include"):
        'value backed by scope-owned region "scratch" escapes via return',
    # An enum can have operators of its own. Stage1 says which one is missing and how to add it.
    ("aggregate_operand.pos.elisa", 18, "operator requires numeric operands"):
        "Shape has no *; give it one with",
    # Stage1 says how texts are compared, and names the operator that is written.
    ("container_equality.pos.elisa", 7, "aggregate values do not support =="):
        "aggregate values do not support ==; compare their contents explicitly, as `left",
    ("container_equality.pos.elisa", 10, "aggregate values do not support =="):
        "aggregate values do not support !=; compare their contents explicitly, as `left",
    ("container_equality.pos.elisa", 20, "aggregate values do not support =="):
        "aggregate values do not support ==; compare their contents explicitly, as `left",
    # Stage1 names the field that is called.
    ("argument_count_of_function_values.pos.elisa", 20, 'function "func" expects 1 arguments, got 0'):
        'function "act" expects 1 arguments, got 0',
    # Stage1 points at the arm that gives the optional, Stage0 at the declaration.
    ("optional_beside_value.pos.elisa", 30, 'variable "own" expects usize, got usize?'):
        (32, 'variable "own" expects usize, got usize?'),
}

def as_key(defect):
    """DEFECT with its lines as a tuple, which a dictionary takes."""
    return defect[0], defect[1], tuple(defect[2]), defect[3]

def wanted_elsewhere(defect, stage1):
    """The entry of WANTED_ELSEWHERE that DEFECT meets, or None."""
    fixture, line, _, message = defect
    for entry, own in WANTED_ELSEWHERE.items():
        own_line, own_message = own if isinstance(own, tuple) else (line, own)
        if entry[:2] == (fixture, line) and message.startswith(entry[2]) \
                and any(at == own_line and text.startswith(own_message) for (at, text) in stage1):
            return entry
    return None

def compare(path):
    s0 = stage0_rows(path)
    if not s0:
        return 0, 0, [], set()
    s1 = stage1_rows(path)
    spoken = {message for (_, message) in s1}          # messages stage1 emits at all
    total = agree = 0
    defects = []
    for (line, message), count in sorted(s0.items()):
        if message not in spoken:
            continue                                    # diagnostics_diff's business
        total += count
        matched = min(count, s1[(line, message)])
        agree += matched
        for _ in range(count - matched):
            elsewhere = sorted({l for (l, m) in s1 if m == message})
            defects.append((os.path.basename(path), line, elsewhere, message))
    met = {defect: wanted_elsewhere(defect, s1) for defect in map(as_key, defects)}
    return (total, agree, [defect for defect in defects if met[as_key(defect)] is None],
            {entry for entry in met.values() if entry is not None})

# The fixtures sit in topic folders below FIXTURES.
paths = sorted(os.path.join(folder, name)
               for folder, _, names in os.walk(FIXTURES) for name in names if name.endswith(".elisa"))
# The gate gives this check its share of the host in ELISA_JOBS; run alone it uses up to 8.
workers = max(1, int(os.environ.get("ELISA_JOBS") or min(8, os.cpu_count() or 4)))
total = agree = 0
all_defects = []
all_met = set()
with ThreadPoolExecutor(max_workers=workers) as pool:
    for fixture_total, fixture_agree, defects, met in pool.map(compare, paths):
        total += fixture_total
        agree += fixture_agree
        all_defects.extend(defects)
        all_met |= met

if VERBOSE:
    for name, line, elsewhere, message in all_defects:
        where = ",".join(str(l) for l in elsewhere) or "-"
        sys.stderr.write("LINE %s: stage0=%d stage1=%s | %s\n" % (name, line, where, message[:90]))

try:
    baseline = int(open(BASELINE).read().strip())
except (IOError, ValueError):
    baseline = 0
print("diagnostic line parity: %d stage0 messages, %d agree, %d refused in other words on purpose, "
      "%d at the wrong line or missing a repeat (ratchet <= %d)"
      % (total, agree, len(all_met), len(all_defects), baseline))
present = {os.path.basename(path) for path in paths}
unused = [entry for entry in WANTED_ELSEWHERE if entry[0] in present and entry not in all_met]
for fixture, line, message in unused:
    sys.stderr.write("WANTED_ELSEWHERE no longer applies, remove it: %s:%d %s\n" % (fixture, line, message))
if unused:
    sys.exit(1)
if len(all_defects) > baseline:
    sys.stderr.write("diagnostic line parity FAILED: %d defect(s) exceeds the ratchet %d\n"
                     % (len(all_defects), baseline))
    sys.exit(1)
if len(all_defects) < baseline:
    print("  ratchet can be lowered to %d (edit %s)" % (len(all_defects), BASELINE))
PYEOF
