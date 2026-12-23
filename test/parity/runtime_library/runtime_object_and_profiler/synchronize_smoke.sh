#!/usr/bin/env bash
# Stable storage from elisacore_std/posix_file.elisa: run the fixture on the host, which writes a
# file and synchronizes its contents and its name, and compile it for each POSIX target and Windows. Darwin
# must ask for F_FULLFSYNC, since its fsync leaves data in the drive's cache, and fall back to
# fsync where a filesystem refuses it; Linux and FreeBSD have only fsync.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/code_generation/synchronize/synchronized_publication.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-synchronize.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "synchronize_smoke FAIL: $1" >&2; exit 1; }

"$STAGE1" -Wnever-leak=strict -emit exe -O2 -o "$WORK/probe" "$SOURCE" >"$WORK/host.out" 2>&1 \
    || fail "the host build failed: $(cat "$WORK/host.out")"
! grep -q "warning" "$WORK/host.out" || fail "the host build warned: $(cat "$WORK/host.out")"
(cd "$WORK" && ./probe) || fail "step $? did not hold on the host"
[[ ! -e "$WORK/published" ]] || fail "the fixture left its file behind"

for triple in aarch64-apple-macosx13.0 x86_64-unknown-linux-gnu x86_64-unknown-freebsd; do
    "$STAGE1" -emit llvm -O0 -target-triple "$triple" -o "$WORK/$triple.ll" "$SOURCE" >"$WORK/$triple.out" 2>&1 \
        || fail "$triple did not compile: $(cat "$WORK/$triple.out")"
    grep -q "@fsync(" "$WORK/$triple.ll" || fail "$triple does not synchronize with fsync"
done
grep -Eq "call i32 \(i32, i32, \.\.\.\) @fcntl\(i32 %[^,]*, i32 51" "$WORK/aarch64-apple-macosx13.0.ll" \
    || fail "macOS does not ask for F_FULLFSYNC"
for triple in x86_64-unknown-linux-gnu x86_64-unknown-freebsd; do
    ! grep -Eq "@fcntl\(i32 %[^,]*, i32 51" "$WORK/$triple.ll" || fail "$triple asks for a Darwin-only fcntl command"
done
"$STAGE1" -emit llvm -O0 -target-triple aarch64-w64-windows-gnu -o "$WORK/windows.ll" "$SOURCE" >"$WORK/windows.out" 2>&1 \
    || fail "Windows did not compile: $(cat "$WORK/windows.out")"
grep -q "@FlushFileBuffers(" "$WORK/windows.ll" || fail "Windows does not synchronize with FlushFileBuffers"
echo 'synchronize smoke OK'
