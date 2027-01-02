#!/usr/bin/env bash
# A value of an enum is one of an enum that extends it only where a test has shown it: accepted behind
# the test, and refused without one, after a change of the value, and where only one way has the test.
# What holds such an enum is read as one that holds the parent, and never changed as one.
#
# Usage: test/parity/control_flow_and_patterns/pattern_matching/derived_enums_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FIXTURES="$ROOT/test/fixtures/derived_enums"
export ELISA_STAGE1_BIN="${ELISAC:-$ROOT/bin/elisac-stage1}" ELISA_DIAGNOSTIC_STYLE=plain
work="$(mktemp -d "${TMPDIR:-/tmp}/derived-enums.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "derived enums smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
  for name in tested lent; do
    bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit exe -o "$work/program" "$FIXTURES/$name.elisa" \
      > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "$name.elisa is refused at $level"; }
    status=0
    "$work/program" || status=$?
    [ "$status" -eq 0 ] || fail "check $status of $name.elisa is wrong at $level"
  done
done

! bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$work/refused.o" "$FIXTURES/untested.elisa" > "$work/log" 2>&1 ||
  fail "a value that nothing has tested is accepted"
lines="$(sed -nE 's/^.*untested\.elisa:([0-9]+):[0-9-]+: .*Child.*/\1/p' "$work/log" | sort -nu | tr '\n' ' ')"
[ "$lines" = "23 26 29 34 38 41 44 48 51 54 58 64 70 73 78 83 88 " ] || { cat "$work/log" >&2; fail "refused at lines '$lines'"; }
grep -q 'variable "other" expects Child, got Base; Base.Red, Base.Blue, Other.Cyan are no cases of Child; take the value in an arm "Child other:" of a match, or test a name with "is Child" first' "$work/log" ||
  { cat "$work/log" >&2; fail "the refusal does not show the test"; }

! bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$work/refused.o" "$FIXTURES/changed_as_parent.elisa" > "$work/log" 2>&1 ||
  fail "a value that holds the enum is changed as one of its parent"
lines="$(sed -nE 's/^.*changed_as_parent\.elisa:([0-9]+):[0-9-]+: .*Child.*/\1/p' "$work/log" | sort -nu | tr '\n' ' ')"
[ "$lines" = "63 66 69 72 75 78 81 84 87 90 93 96 100 103 106 109 112 113 118 121 124 127 130 133 136 139 140 144 148 " ] || { cat "$work/log" >&2; fail "changed at lines '$lines'"; }
for advice in 'lend a darray[Base] made from it, or declare it as one' 'give a copy, .clone(), or the value itself with "move"'; do
  grep -qF "$advice" "$work/log" || { cat "$work/log" >&2; fail "no refusal says: $advice"; }
done

# What tests show is carried through every branch after them: twice as many branches take at most
# twice the memory and the time.
python3 - "$ROOT/scripts/elisac_stage1.sh" "$work/branches.elisa" <<'PYTHON' || fail "tested values cost more after each branch"
import os, subprocess, sys
compiler, source = sys.argv[1:]
HEAD = """enum Base:
    Red
enum Child is Base:
    Green
enum Last is Child:
    Blue
def rank(value: Child) -> i64: 1
def ranked(first: Base, second: Base, chosen: bool) -> i64:
    return 0 if not (first is Child) or not (second is Last)
    count: mutable i64 = 0
"""
PLAIN = """    if chosen:
        count <- count + 1
    else:
        count <- count + 2
"""
LOOP = """    if chosen:
        for step in 0..<3 |count|:
            count <- count + rank(first) if first is Child.Green
    else:
        count <- count + rank(second)
"""
for branch in (PLAIN, LOOP):
    before = None
    for branches in (12, 24, 48):
        with open(source, "w") as program:
            program.write(HEAD + branch * branches + "    count + rank(first) + rank(second)\n")
        process = subprocess.Popen(["bash", compiler, "-emit", "check", source], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        _, status, used = os.wait4(process.pid, 0)
        seconds = used.ru_utime + used.ru_stime
        if status != 0:
            sys.exit(f"{branches} branches are refused")
        # A tenth of a second covers what the start of the compiler varies by.
        if before and (used.ru_maxrss > 2 * before[0] or seconds > 2 * before[1] + 0.1):
            sys.exit(f"{branches} branches take {used.ru_maxrss} and {seconds:.2f} s, half as many {before[0]} and {before[1]:.2f} s")
        before = used.ru_maxrss, seconds
PYTHON
echo "derived enums smoke OK"
