#!/usr/bin/env bash
# What SharedLibraries::open says of a file that holds no whole library (elisacore_std/platform/library_files.elisa):
# one that was cut short, an empty one, one with a wrong header, a folder and none at all. The loader of Linux would
# take the first and the program die of it, so an exit by a signal fails here too. A whole library still opens.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
FIXTURES="$ROOT/test/repro/code_generation/shared_libraries"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-library-files.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "library_files_smoke FAIL: $1" >&2; exit 1; }

"$STAGE1" -emit obj -O2 -o "$WORK/doubling.o" "$FIXTURES/doubling_library.elisa" >"$WORK/library.out" 2>&1 \
    || fail "the library did not compile: $(cat "$WORK/library.out")"
cc -shared -o "$WORK/whole.so" "$WORK/doubling.o" || fail "the library did not link"
for level in -O0 -O2; do
    "$STAGE1" -Wnever-leak=strict -emit exe "$level" -o "$WORK/probe$level" "$FIXTURES/library_files.elisa" >"$WORK/probe.out" 2>&1 \
        || fail "the program did not compile at $level: $(cat "$WORK/probe.out")"
    ! grep -q "warning" "$WORK/probe.out" || fail "the program warned: $(cat "$WORK/probe.out")"
done

expect() {
    local wanted="$1" file="$2" level code
    for level in -O0 -O2; do
        code=0
        "$WORK/probe$level" "$WORK/$file" || code=$?
        [ "$code" = "$wanted" ] || fail "$file gave $code at $level, not $wanted"
    done
}

size="$(wc -c <"$WORK/whole.so" | tr -d ' ')"
expect 0 whole.so
# Behind the mark, within the head, behind it, and at a quarter and half of the file.
for length in 8 20 100 $((size / 4)) $((size / 2)); do
    head -c "$length" "$WORK/whole.so" >"$WORK/cut-$length.so"
    expect 4 "cut-$length.so"
done
: >"$WORK/empty.so"
expect 3 empty.so
{ printf 'This'; tail -c +5 "$WORK/whole.so"; } >"$WORK/wrong.so"
expect 3 wrong.so
echo 'no library' >"$WORK/text.so"
expect 3 text.so
mkdir "$WORK/folder.so"
expect 3 folder.so
expect 2 missing.so

# A universal file of macOS holds a library for each kind of processor, one behind the other.
if [ "$(uname -s)" = Darwin ]; then
    echo 'long doubled(long number) { return 2 * number; }' >"$WORK/doubling.c"
    cc -arch arm64 -arch x86_64 -shared -o "$WORK/universal.so" "$WORK/doubling.c" || fail "the universal library did not link"
    size="$(wc -c <"$WORK/universal.so" | tr -d ' ')"
    expect 0 universal.so
    for length in 20 $((size / 2)) $((size - 1)); do
        head -c "$length" "$WORK/universal.so" >"$WORK/universal-$length.so"
        expect 4 "universal-$length.so"
    done
fi
echo 'library files smoke OK'
