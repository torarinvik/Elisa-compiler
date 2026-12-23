#!/usr/bin/env bash
# In a container, a chroot or a build sandbox without /proc the compiler still knows its own
# folder, and so recognises its standard library: a program that includes a part which may use
# what the library keeps to itself compiles, however the compiler was started. Where the system
# tells nothing, the compiler says so.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
if [[ "$(uname -s)" != Linux || "$(id -u)" != 0 ]]; then
    echo "compiler without proc smoke SKIP (needs Linux and the right to change the root folder)"
    exit 0
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-without-proc.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "compiler without proc smoke FAIL: $1" >&2; exit 1; }

# A root folder with the compiler, its standard library, `env`, and the libraries they load.
FOLDER="$WORK/root"
mkdir -p "$FOLDER/compiler/bin" "$FOLDER/work" "$FOLDER/tmp"
cp "$STAGE1" "$FOLDER/compiler/bin/elisac-stage1"
cp -R "$ROOT/elisacore_std" "$FOLDER/compiler/"
ENV="$(command -v env)"
cp -L "$ENV" "$FOLDER/env"
while IFS= read -r library; do
    mkdir -p "$FOLDER$(dirname "$library")"
    cp -L "$library" "$FOLDER$library"
done < <(ldd "$STAGE1" "$ENV" | grep -oE '/[^ ]+' | grep -v ':$' | sort -u)

cat >"$FOLDER/work/tasks.elisa" <<'ELISA'
include "std:elisacore_runtime.elisa"

global mutable last_stored: AtomicCell[i64] = zeroed

def remember(value: i64) -> void:
    can Atomics.Store, Global{Read,Write}:
        atomic_store_release(&last_stored, value)

def main() -> i32:
    can Memory.Allocate, Abort.Panic, Parallel, Atomics.Load, Global{Read,Write}:
        nursery workers(2):
            submit remember(42)
        return atomic_load_acquire(&last_stored).i32()
ELISA

# compile COMMAND...: COMMAND, run in the folder /work of the root, starts the compiler. The
# variable names the library's folder, as the wrapper does, but does not vouch for it.
compile() {
    chroot "$FOLDER" /env -i -C /work PATH=/compiler/bin ELISA_STAGE1_ROOT=/compiler "$@" \
        -emit obj -o /work/tasks.o /work/tasks.elisa >"$WORK/log" 2>&1
}
compiles() {
    local name="$1"
    shift
    rm -f "$FOLDER/work/tasks.o"
    compile "$@" || { cat "$WORK/log" >&2; fail "$name does not compile the program"; }
    [[ -s "$FOLDER/work/tasks.o" ]] || fail "$name wrote no object"
}

[[ ! -e "$FOLDER/proc" ]] || fail "the root has a /proc"
compiles "the full path" /compiler/bin/elisac-stage1
compiles "a relative path" ../compiler/bin/elisac-stage1
compiles "a name on PATH" elisac-stage1
ln -s compiler/bin/elisac-stage1 "$FOLDER/linked"
compiles "a symbolic link" /linked

# `start FILE NAME ARGUMENTS...` starts the open FILE under NAME. The system then keeps no path
# of the compiler, and only NAME can lead to it.
cat >"$WORK/start.c" <<'C'
#define _GNU_SOURCE
#include <fcntl.h>
#include <unistd.h>

int main(int count, char **arguments) {
    extern char **environ;
    return count > 2 ? fexecve(open(arguments[1], O_RDONLY), arguments + 2, environ) : 1;
}
C
"${ELISA_CLANG:-clang}" -o "$FOLDER/start" "$WORK/start.c"
compiles "an open file, called by its path" /start /compiler/bin/elisac-stage1 ../compiler/bin/elisac-stage1
compiles "an open file, called by a name on PATH" /start /compiler/bin/elisac-stage1 elisac-stage1
! compile /start /compiler/bin/elisac-stage1 nowhere || fail "it compiled without knowing its own folder"
grep -q 'cannot tell where its own file lies' "$WORK/log" || { cat "$WORK/log" >&2; fail "the error does not say what is wrong"; }
echo "compiler without proc smoke OK"
