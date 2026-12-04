#!/usr/bin/env bash
# monotonic_microseconds() from elisacore_std/elisacore_runtime_clock.elisa: run the
# fixture on the host (readings never go backwards; a 20 ms sleep advances the clock by at
# least 20000 microseconds), and compile it for each other operating system it supports.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/monotonic_clock.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-monotonic-clock.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "monotonic_clock_smoke FAIL: $1" >&2; exit 1; }

"$STAGE1" -emit exe -O2 -o "$WORK/probe" "$SOURCE" >/dev/null
"$WORK/probe" || fail "check $? did not hold on the host"

for triple in x86_64-w64-windows-gnu aarch64-unknown-linux-gnu x86_64-unknown-freebsd; do
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$SOURCE" >"$WORK/$triple.out" 2>&1 \
        || fail "$triple did not compile: $(cat "$WORK/$triple.out")"
done
echo 'monotonic clock smoke OK'
