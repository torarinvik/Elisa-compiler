#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `-o` may name a symbolic link, a named pipe or a device. The compiler writes the file behind the
# link, or into the pipe or the device, and the name itself stays, also when the compile fails.
# `-emit obj -o /dev/null` as root removed /dev/null.
#
# The device is a copy of the null device in a scratch folder, made only where this runs as root on
# Linux and the folder may hold devices. Nothing here writes to a real one.
#
# Usage: test/parity/driver_and_tooling/emit_parity/output_place_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
WRAPPER="$REPO_ROOT/scripts/elisac_stage1.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/output-place.XXXXXX")"
reader=""
trap '[ -z "$reader" ] || kill "$reader" 2>/dev/null || true; rm -rf "$work"' EXIT
fail() { echo "output place smoke FAIL: $*" >&2; exit 1; }
export ELISA_STAGE1_CACHE_DIR="$work/cache"
# Where the compiler makes its scratch folders; those for outputs have to be gone at the end.
mkdir "$work/scratch"
export TMPDIR="$work/scratch"

cat > "$work/good.elisa" <<'EOF'
def twice(number: i32) -> i32:
    number * 2
def main() -> i32:
    twice(3) - 6
EOF
# The check accepts this one, and its link fails.
cat > "$work/unlinked.elisa" <<'EOF'
extern a_function_that_nothing_defines() -> i32
def main() -> i32:
    a_function_that_nothing_defines()
EOF

# compiled LABEL COMMAND...: the command succeeds.
compiled() {
    local label="$1"; shift
    "$@" > "$work/log" 2>&1 || fail "$label: exit $?: $(grep -v 'warning:' "$work/log" | head -2 || true)"
}

# places LABEL COMMAND...: the command with `-o OUTPUT good.elisa` writes a link and a pipe.
places() {
    local label="$1"; shift
    compiled "$label, a file" "$@" -o "$work/plain" "$work/good.elisa"
    [ -s "$work/plain" ] || fail "$label: wrote nothing"

    local before
    for before in absent present; do
        rm -f "$work/behind" "$work/link"
        [ "$before" = absent ] || echo earlier > "$work/behind"
        ln -s behind "$work/link"
        compiled "$label, a link to a file that is $before" "$@" -o "$work/link" "$work/good.elisa"
        [ -L "$work/link" ] || fail "$label: the link is gone (file $before)"
        same "$label, a link to a file that is $before" "$work/behind"
    done

    rm -f "$work/pipe" "$work/got"
    mkfifo "$work/pipe"
    cat "$work/pipe" > "$work/got" & reader=$!
    compiled "$label, a pipe" "$@" -o "$work/pipe" "$work/good.elisa"
    [ -p "$work/pipe" ] || fail "$label: the pipe is gone"
    wait "$reader"; reader=""
    same "$label, a pipe" "$work/got"

    if [ -c "$work/device" ]; then
        compiled "$label, a device" "$@" -o "$work/device" "$work/good.elisa"
        [ -c "$work/device" ] || fail "$label: the device is gone"
    fi
}

# same LABEL FILE: the file has what a plain output has. An executable holds the name of its
# object, so it is run instead.
runs=false
same() {
    if "$runs"; then
        chmod u+x "$2" && "$2" || fail "$1: the program does not run"
    else
        cmp -s "$work/plain" "$2" || fail "$1: other bytes than in a plain file"
    fi
}

if [ "$(id -u)" = 0 ] && [ "$(uname -s)" = Linux ] && mknod "$work/device" c 1 3 2>/dev/null; then
    { : > "$work/device"; } 2>/dev/null || rm -f "$work/device"
fi

places "obj" "$ELISAC" -emit obj
places "obj -O2 in four parts" env ELISA_STAGE1_JOBS=4 "$ELISAC" -O2 -emit obj
places "obj through the script" bash "$WRAPPER" -emit obj
places "llvm" "$ELISAC" -emit llvm
places "bc" "$ELISAC" -emit bc
runs=true
places "exe" "$ELISAC" -emit exe
# The file behind a link may be run at once, as a plain executable may.
rm -f "$work/behind"
compiled "exe, a new file behind a link" "$ELISAC" -emit exe -o "$work/link" "$work/good.elisa"
"$work/link" || fail "exe: the program behind the link does not run"

# These kinds write further files beside the output, named after it, so only a link stands for it.
# packaged KIND NAME SOURCE FIRST_BYTES: the file behind the link NAME starts as such a file does.
packaged() {
    rm -f "$work/behind"
    ln -s behind "$work/$2"
    compiled "$1, a link" "$ELISAC" -emit "$1" -o "$work/$2" "$work/$3"
    [ -L "$work/$2" ] || fail "$1: the link is gone"
    [ "$(head -c 8 "$work/behind" | LC_ALL=C tr -d '\000\001')" = "$4" ] || fail "$1: another file is behind the link"
}
cat > "$work/exported.elisa" <<'EOF'
def twice(number: i32) -> i32:
    number * 2
export fn exported_twice(number: i32) -> i32 = twice
EOF
packaged c-archive packed.a exported.elisa '!<arch>'
if command -v "${WASM_LD:-wasm-ld}" >/dev/null 2>&1; then packaged wasm packed.wasm exported.elisa asm; else echo "note: no wasm-ld, wasm not tried"; fi

# A compile that fails leaves the name, and the file behind a link.
echo earlier > "$work/behind"
for output in link pipe device; do
    [ -e "$work/$output" ] || continue
    if "$ELISAC" -emit exe -o "$work/$output" "$work/unlinked.elisa" > "$work/log" 2>&1; then fail "linked a function that nothing defines"; fi
done
[ -L "$work/link" ] && [ "$(cat "$work/behind")" = earlier ] || fail "a failed link step changed the link or its file"
[ -p "$work/pipe" ] || fail "a failed link step removed the pipe"
left="$(find "$TMPDIR" -maxdepth 1 -name 'elisa-output-*' | head -1)"
[ -z "$left" ] || fail "a scratch folder stays behind: $left"
echo "output place smoke OK$([ -c "$work/device" ] || echo ' (no device: needs root on Linux)')"
