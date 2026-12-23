#!/usr/bin/env bash
# What a program leaves behind when it panics, with its output in a file as in a build log or a
# test run. The report belongs on the standard error output, and there in full: abort() need not
# write out what C's streams hold, and glibc's does not. What the program itself had printed
# comes first. A failed contract reports the same way, and so does the runtime object.
# Usage: test/parity/runtime_library/runtime_object_and_profiler/panic_report_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-panic-report.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "panic_report_smoke FAIL: $1" >&2; exit 1; }

# puts() writes to C's standard output stream, which holds the text back when it leads to a file.
cat > "$WORK/panics.elisa" <<'EOF'
extern puts(text: cstr) -> i32

def checked(value: i64) -> i64:
    _ = puts("before")
    panic("negative") if value < 0
    value

def main() -> i32:
    checked(-1).i32()
EOF
cat > "$WORK/breaks.elisa" <<'EOF'
extern puts(text: cstr) -> i32

def halved(value: i64) -> i64:
    ensure result > 0
    _ = puts("before")
    value / 2

def main(arguments: i32) -> i32:
    halved(arguments.i64()).i32()
EOF

# A shell reports a program that a signal ended on its own error output, so a shell of its own
# runs the program, with only the program's outputs in the files.
run_apart() { elisa_run_timeout 20 bash -c '"$0" >"$1" 2>"$2"' "$1" "$WORK/out" "$WORK/err" 2>/dev/null; }
run_together() { elisa_run_timeout 20 bash -c '"$0" >"$1" 2>&1' "$1" "$WORK/both" 2>/dev/null; }

# expect_report NAME LEVEL MESSAGE: runs the program with its two outputs apart, then together.
expect_report() {
    local program="$WORK/$1-$2" report="panic at $1.elisa:$3" status=0
    "$STAGE1" -emit exe "-$2" -o "$program" "$WORK/$1.elisa" >"$WORK/log" 2>&1 || fail "$1 did not compile at $2: $(cat "$WORK/log")"
    run_apart "$program" || status=$?
    [[ "$status" -eq 134 ]] || fail "$1 at $2 ended with $status, not with abort's 134"
    [[ "$(cat "$WORK/out")" == before ]] || fail "$1 at $2 printed: $(cat "$WORK/out")"
    [[ "$(head -1 "$WORK/err")" == "$report" ]] || fail "$1 at $2 reported '$(head -1 "$WORK/err")', not '$report'"
    [[ "$(sed -n 2p "$WORK/err")" == backtrace: ]] || fail "$1 at $2 gives no frames: $(cat "$WORK/err")"
    run_together "$program" || true
    [[ "$(head -2 "$WORK/both")" == "before"$'\n'"$report" ]] || fail "$1 at $2 mixes its outputs: $(cat "$WORK/both")"
}
for level in O0 O2; do
    expect_report panics "$level" '5:5: negative'
done
expect_report breaks O0 '4:19: postcondition failed'

# The runtime object's own reporter. printf there would leave its message in the stream.
# llvm-nm puts nothing before the names of an object for macOS.
"$ELISA_LLVM_BIN_DIR/llvm-nm" --undefined-only "$RUNTIME" >"$WORK/names" || fail "no symbols in $RUNTIME"
grep -Eq '(^| )_?dprintf$' "$WORK/names" || fail "the runtime object does not write its panics to the standard error output"

# FreeBSD names the stream as macOS does. Windows has no dprintf, and its error stream no buffer.
# The host of a WebAssembly module offers printf alone.
expect_writer() {
    local name
    "$STAGE1" -emit llvm -O0 -target-triple "$1" -o "$WORK/writer.ll" "$WORK/panics.elisa" >"$WORK/log" 2>&1 \
        || fail "$1 did not compile: $(cat "$WORK/log")"
    for name in "${@:2}"; do
        grep -Eq "@$name(\(| = )" "$WORK/writer.ll" || fail "a panic for $1 does not use $name"
    done
}
expect_writer x86_64-unknown-linux-gnu stdout fflush dprintf
expect_writer aarch64-alpine-linux-musl stdout fflush dprintf
expect_writer arm64-apple-macosx14.0.0 __stdoutp fflush dprintf
expect_writer x86_64-unknown-freebsd __stdoutp fflush dprintf
expect_writer x86_64-w64-windows-gnu fflush __acrt_iob_func fprintf
expect_writer wasm32-unknown-unknown printf
echo 'panic report smoke OK: a panic and a failed contract report on the standard error output'
