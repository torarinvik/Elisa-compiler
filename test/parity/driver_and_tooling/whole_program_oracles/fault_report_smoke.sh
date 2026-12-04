#!/usr/bin/env bash
# A fault inside the compiler must end in an internal-error report and exit
# status 70, never in a bare signal. Stage1 with no arguments waits for its
# program on standard input; the fault is delivered to it there as a signal.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fault-report.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "fault report smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE1" ]] || fail "stage1 unavailable"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) echo "fault report smoke SKIP: no POSIX signals to deliver"; exit 0 ;;
esac

for signal_name in SEGV TRAP; do
    mkfifo "$WORK/input"
    "$STAGE1" <"$WORK/input" >"$WORK/out.txt" 2>"$WORK/err.txt" &
    compiler=$!
    # Hold the pipe open so the compiler keeps waiting for its program.
    exec 3>"$WORK/input"
    # The handler is installed before the compiler reads anything; give it time to start.
    sleep 1
    kill -s "$signal_name" "$compiler"
    status=0
    wait "$compiler" || status=$?
    exec 3>&-
    rm -f "$WORK/input"
    [[ "$status" -eq 70 ]] || fail "SIG$signal_name ended the compiler with status $status, not 70"
    grep -q '^elisac: internal compiler error: .* while reading and checking the program\.$' "$WORK/err.txt" || {
        cat "$WORK/err.txt" >&2
        fail "SIG$signal_name did not produce the internal-error report"
    }
    grep -q 'This is a bug in the compiler' "$WORK/err.txt" || fail "SIG$signal_name report did not say the bug is the compiler's"
    echo "  SIG$signal_name: reported as an internal compiler error"
done
echo "fault report smoke OK"
