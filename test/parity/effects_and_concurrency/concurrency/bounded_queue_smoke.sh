#!/usr/bin/env bash
# Queues between threads with a limit, elisacore_std/bounded_queues.elisa: order, refusals, waits that end in time and
# closing, on the host. Other systems compile it.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/concurrency/bounded_queue_checks.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-bounded-queue.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "bounded_queue_smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    "$STAGE1" -Wnever-leak=strict -emit exe $level -o "$WORK/checks" "$SOURCE" >"$WORK/said" 2>&1 \
        || fail "$level did not compile: $(cat "$WORK/said")"
    ! grep -q "warning" "$WORK/said" || fail "$level warned: $(cat "$WORK/said")"
    status=0
    elisa_run_timeout 60 "$WORK/checks" || status=$?
    [[ $status == 0 ]] || fail "check $status does not hold at $level"
done
printf 'include "std:bounded_queues.elisa"\n\ndef main() -> i32:\n    0\n' >"$WORK/alone.elisa"
"$STAGE1" -emit obj -O0 -o "$WORK/alone.o" "$WORK/alone.elisa" >"$WORK/said" 2>&1 \
    || fail "the queues do not compile on their own: $(cat "$WORK/said")"
for triple in aarch64-unknown-linux-gnu x86_64-unknown-freebsd aarch64-apple-macosx13.0 x86_64-w64-windows-gnu; do
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$SOURCE" >"$WORK/said" 2>&1 \
        || fail "$triple did not compile: $(cat "$WORK/said")"
done
echo 'bounded queue smoke OK'
