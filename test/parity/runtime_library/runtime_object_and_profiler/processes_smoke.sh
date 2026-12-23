#!/usr/bin/env bash
# Child processes from elisacore_std/elisacore_processes.elisa and command lines for Windows from
# platform/windows_command_line.elisa: run both fixtures on the host, in a directory of their own,
# and compile them for each other supported target. On Windows the fixtures run the same way.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCES="$ROOT/test/repro/code_generation/processes"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-processes.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "processes_smoke FAIL: $1" >&2; exit 1; }

mkdir "$WORK/run"
for name in windows_command_line child_processes; do
    "$STAGE1" -Wnever-leak=strict -emit exe -O2 -o "$WORK/$name" "$SOURCES/$name.elisa" >"$WORK/$name.out" 2>&1 \
        || fail "the host build of $name failed: $(cat "$WORK/$name.out")"
    ! grep -q "warning" "$WORK/$name.out" || fail "the host build of $name warned: $(cat "$WORK/$name.out")"
    (cd "$WORK/run" && "$WORK/$name") || fail "check $? of $name did not hold on the host"
done
[[ -z "$(ls -A "$WORK/run")" ]] || fail "the fixtures left files behind"

for triple in aarch64-w64-windows-gnu x86_64-w64-windows-gnu x86_64-unknown-linux-gnu x86_64-unknown-freebsd; do
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$SOURCES/child_processes.elisa" \
        >"$WORK/$triple.out" 2>&1 || fail "$triple did not compile: $(cat "$WORK/$triple.out")"
done
echo 'processes smoke OK'
