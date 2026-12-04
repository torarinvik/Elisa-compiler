#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `include "@std/<file>"` is another spelling of `include "std:<file>"`: it names a file of
# the running compiler's standard library, not one beside the including file, so a
# program outside the compiler tree needs no path to the install. ELISA_STAGE1_ROOT
# chooses the installation; a missing std file is reported; plain relative includes keep
# their meaning.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
tmp_root="$(cd -P -- "${TMPDIR:-/tmp}" && pwd)" || exit $?
WORK="$(mktemp -d "$tmp_root/elisa-std-include.XXXXXX")" || exit $?
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

pass=0; total=0
check() { total=$((total + 1)); if "$@"; then pass=$((pass + 1)); else echo "  FAIL ${CASE}"; fi; }

# A program far from the compiler tree, using the libm bindings of the std math module.
cat >"$WORK/uses_std.elisa" <<'PROGRAM'
include "@std/elisacore_math.elisa"

def main() -> i64:
    return 42 if floor(sqrt(2.0) * 10.0) == 14.0 else 1
PROGRAM

CASE="deps: @std/elisacore_math.elisa resolves into the compiler's elisacore_std"
check bash -c '"$1" -emit deps -o "$2/uses_std.deps" "$2/uses_std.elisa" >/dev/null 2>&1 && grep -q "elisacore_std/elisacore_math.elisa" "$2/uses_std.deps"' _ "$STAGE1" "$WORK"

CASE="run: a program including @std/elisacore_math.elisa builds and returns 42"
check bash -c 'bash "$1/scripts/elisac_stage1.sh" -emit exe -o "$2/uses_std" "$2/uses_std.elisa" >/dev/null 2>&1; "$2/uses_std"; [ $? -eq 42 ]' _ "$ROOT" "$WORK"

CASE="root: ELISA_STAGE1_ROOT chooses the installation whose std is included"
mkdir -p "$WORK/install/elisacore_std"
printf 'def std_answer() -> i64:\n    return 42\n' >"$WORK/install/elisacore_std/answer.elisa"
printf 'include "@std/answer.elisa"\n\ndef main() -> i64:\n    return std_answer()\n' >"$WORK/uses_alternative.elisa"
check bash -c 'ELISA_STAGE1_ROOT="$2/install" "$1" -emit deps -o "$2/uses_alternative.deps" "$2/uses_alternative.elisa" >/dev/null 2>&1 && grep -q "install/elisacore_std/answer.elisa" "$2/uses_alternative.deps"' _ "$STAGE1" "$WORK"

CASE="missing: including a std file that does not exist is an error"
printf 'include "@std/no_such_module.elisa"\n\ndef main() -> i64:\n    return 0\n' >"$WORK/missing.elisa"
check bash -c '! "$1" -emit deps -o "$2/missing.deps" "$2/missing.elisa" >/dev/null 2>&1' _ "$STAGE1" "$WORK"

CASE="relative: a plain relative include still resolves beside the including file"
mkdir -p "$WORK/relative"
printf 'def relative_answer() -> i64:\n    return 42\n' >"$WORK/relative/library.elisa"
printf 'include "relative/library.elisa"\n\ndef main() -> i64:\n    return relative_answer()\n' >"$WORK/uses_relative.elisa"
check bash -c '"$1" -emit deps -o "$2/uses_relative.deps" "$2/uses_relative.elisa" >/dev/null 2>&1 && grep -q "relative/library.elisa" "$2/uses_relative.deps"' _ "$STAGE1" "$WORK"

echo "std include prefix smoke: $pass/$total"
[ "$pass" -eq "$total" ]
