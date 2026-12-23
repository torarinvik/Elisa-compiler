#!/usr/bin/env bash
# A finished compiler installs, compiles, links and runs a program where there is no Python.
# Every name of a Python that a shell would look up is one here that notes the attempt and
# fails, and the folders on PATH hold no other.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
if [[ "$STAGE1" != "$ROOT/bin/elisac-stage1" ]]; then
    echo "installed compiler without python smoke SKIP (only this tree's own product can be installed)"
    exit 0
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa installed.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "installed compiler without python smoke FAIL: $1" >&2; exit 1; }

mkdir "$WORK/blocked"
for name in python python2 python3 python3.{9..16} python3-config python3.{9..16}-config; do
    printf '#!/bin/sh\necho "%s $*" >>"%s"\nexit 97\n' "$name" "$WORK/attempts" >"$WORK/blocked/$name"
    chmod +x "$WORK/blocked/$name"
done

# COMMAND without Python, and without what a developer's shell says about the compiler.
without_python() {
    env -i HOME="$WORK/home" PATH="$WORK/blocked:$PATH" LLVM_CONFIG="$LLVM_CONFIG" \
        ELISA_BREW_BIN="$WORK/blocked" ELISAC_PREFIX="$WORK/prefix" "$@"
}

cat >"$WORK/sum.elisa" <<'ELISA'
def main() -> i32:
    values: darray[i64] = [value * value for value in 0..<5]
    (total + value for value in values with total: i64 = 12).i32()
ELISA

without_python bash "$ROOT/scripts/install_stage1.sh" >"$WORK/log" 2>&1 || { cat "$WORK/log" >&2; fail "it does not install"; }
without_python "$WORK/prefix/elisac-stage1" -emit exe -o "$WORK/sum" "$WORK/sum.elisa" >"$WORK/log" 2>&1 || {
    cat "$WORK/log" >&2
    fail "the installed compiler does not build a program"
}
status=0
"$WORK/sum" || status=$?
[[ "$status" == 42 ]] || fail "the program ended with $status instead of 42"
[[ ! -e "$WORK/attempts" ]] || { cat "$WORK/attempts" >&2; fail "it tried to start Python"; }
echo "installed compiler without python smoke OK"
