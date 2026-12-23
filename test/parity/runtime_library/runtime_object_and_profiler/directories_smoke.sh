#!/usr/bin/env bash
# Directories from elisacore_std/elisacore_directories.elisa: run the fixture on the host over
# a directory holding two files and a directory (each name read once, `.` and `..` left out, a
# missing directory reported as an error) and making others beside it, and compile it for each other target it supports.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
# The system's own nm need not read the objects of other systems.
source "$ROOT/scripts/platform.sh"
NM="${ELISA_LLVM_NM:-$ELISA_LLVM_BIN_DIR/llvm-nm}"
SOURCE="$ROOT/test/repro/code_generation/directories/directory_entries.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-directories.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "directories_smoke FAIL: $1" >&2; exit 1; }

mkdir -p "$WORK/listed/inner"
: > "$WORK/listed/a.so"
: > "$WORK/listed/b.txt"
"$STAGE1" -Wnever-leak=strict -emit exe -O2 -o "$WORK/probe" "$SOURCE" >"$WORK/host.out" 2>&1 \
    || fail "the host build failed: $(cat "$WORK/host.out")"
! grep -q "warning" "$WORK/host.out" || fail "the host build warned: $(cat "$WORK/host.out")"
"$WORK/probe" "$WORK/listed" || fail "check $? did not hold on the host"
[[ "$(ls -ld "$WORK/listed-made/deep/inner" | cut -c1-10)" == "drwx------" ]] || fail "others may use a directory made for its owner"

for triple in aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu x86_64-unknown-freebsd x86_64-apple-macosx13.0 aarch64-w64-windows-gnu; do
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$SOURCE" >"$WORK/$triple.out" 2>&1 \
        || fail "$triple did not compile: $(cat "$WORK/$triple.out")"
done
"$NM" "$WORK/x86_64-apple-macosx13.0.o" | grep -Fq 'readdir$INODE64' || fail "Intel macOS does not read with readdir\$INODE64"
"$NM" "$WORK/x86_64-unknown-linux-gnu.o" | grep -Eq ' U readdir$' || fail "Linux does not read with readdir"
"$NM" "$WORK/aarch64-w64-windows-gnu.o" | grep -Fq 'FindFirstFileW' || fail "Windows does not read with FindFirstFileW"
echo 'directories smoke OK'
