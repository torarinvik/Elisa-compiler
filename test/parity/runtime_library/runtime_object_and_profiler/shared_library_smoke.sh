#!/usr/bin/env bash
# SharedLibraries from elisacore_std/elisacore_dynamic_library.elisa: run the fixture on the
# host (a function taken from the system C library answers, a missing symbol and a missing
# library are reported as errors), and compile it for each other operating system it supports.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/code_generation/shared_libraries/shared_library.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-shared-library.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "shared_library_smoke FAIL: $1" >&2; exit 1; }

"$STAGE1" -Wnever-leak=strict -emit exe -O2 -o "$WORK/probe" "$SOURCE" >"$WORK/host.out" 2>&1 \
    || fail "the host build failed: $(cat "$WORK/host.out")"
! grep -q "warning" "$WORK/host.out" || fail "the host build warned: $(cat "$WORK/host.out")"
"$WORK/probe" || fail "check $? did not hold on the host"

for triple in x86_64-w64-windows-gnu aarch64-unknown-linux-gnu x86_64-unknown-freebsd; do
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$SOURCE" >"$WORK/$triple.out" 2>&1 \
        || fail "$triple did not compile: $(cat "$WORK/$triple.out")"
done
echo 'shared library smoke OK'
