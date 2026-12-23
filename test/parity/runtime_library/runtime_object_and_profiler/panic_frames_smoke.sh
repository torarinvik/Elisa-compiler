#!/usr/bin/env bash
# A panic writes the frames of the stack with backtrace(3), which some C libraries lack: musl
# on Linux, and the BSDs outside libexecinfo. For those the two functions are weak, so that a
# program links without them and its reports have no frames; elsewhere nothing is asked.
# Usage: test/parity/runtime_library/runtime_object_and_profiler/panic_frames_smoke.sh
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-panic-frames.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "panic_frames_smoke FAIL: $1" >&2; exit 1; }

printf 'def checked(value: i64) -> i64:\n    panic("negative") if value < 0\n    value\n' > "$WORK/checked.elisa"
declaration() {
    "$STAGE1" -emit llvm -O0 -target-triple "$1" -o "$WORK/checked.ll" "$WORK/checked.elisa" > "$WORK/log" 2>&1 \
        || fail "$1 did not compile: $(cat "$WORK/log")"
    grep -E '^declare.* @(backtrace|backtrace_symbols_fd)\(' "$WORK/checked.ll" || true
}

for triple in x86_64-alpine-linux-musl aarch64-unknown-linux-gnu x86_64-unknown-freebsd; do
    declared="$(declaration "$triple")"
    [[ "$(grep -c 'extern_weak' <<< "$declared")" == 2 ]] || fail "$triple needs backtrace to link: $declared"
    grep -q 'icmp ne ptr @backtrace, null' "$WORK/checked.ll" || fail "$triple calls backtrace without asking for it"
done
declared="$(declaration arm64-apple-macosx14.0.0)"
[[ "$(wc -l <<< "$declared" | tr -d ' ')" == 2 && "$declared" != *extern_weak* ]] || fail "macOS always has backtrace: $declared"
declared="$(declaration x86_64-w64-windows-gnu)"
[[ -z "$declared" ]] || fail "Windows has no backtrace: $declared"
echo 'panic frames smoke OK'
