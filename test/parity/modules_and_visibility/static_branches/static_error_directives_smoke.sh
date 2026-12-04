#!/usr/bin/env bash
# `static error("MESSAGE")` fires only in a taken `static if` branch, wherever it stands:
# top level, a module section, a function body. A macOS build of the fixture succeeds;
# a Windows build stops with each message at its line.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/modules_and_visibility/static_scopes/static_error_directives.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-static-error-directives.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "static_error_directives_smoke FAIL: $1" >&2; exit 1; }

"$STAGE1" -emit llvm -target-triple aarch64-apple-darwin -o "$WORK/macos.ll" "$SOURCE" >"$WORK/macos.out" 2>&1 \
    || fail "the macOS build stopped although no branch with a static error is taken: $(cat "$WORK/macos.out")"
if "$STAGE1" -emit llvm -target-triple x86_64-w64-windows-gnu -o "$WORK/windows.ll" "$SOURCE" >"$WORK/windows.out" 2>&1; then
    fail "the Windows build succeeded past its static errors"
fi
for expected in \
    "static_error_directives.elisa:6:5-11: static error: top level refuses windows" \
    "static_error_directives.elisa:11:13-19: static error: module section refuses windows" \
    "static_error_directives.elisa:23:13-19: static error: function body refuses windows"; do
    grep -Fq "$expected" "$WORK/windows.out" || fail "missing '$expected' in: $(cat "$WORK/windows.out")"
done
# The directive inside `one`, which exists only off Windows, stays quiet.
reported="$(grep -c 'static error:' "$WORK/windows.out" || true)"
[ "$reported" = 3 ] || fail "the Windows build reported $reported static errors, expected 3: $(cat "$WORK/windows.out")"
echo 'static error directives smoke OK'
