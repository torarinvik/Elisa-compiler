#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The declaration after the block of an `export pymodule` belongs to the program too. The parser
# used to skip its first line: an `export fn` was gone without a word, a function was refused.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCE="$ROOT/test/repro/python_modules/pymodule_before_declarations.elisa"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "pymodule before declarations smoke FAIL: $1" >&2; exit 1; }

bash "$ROOT/scripts/elisac_stage1.sh" -emit header -o "$WORK/program.h" "$SOURCE" >"$WORK/build.log" 2>&1 || fail "no header: $(cat "$WORK/build.log")"
grep -Fq 'share_of(' "$WORK/program.h" || fail "the export after the block is missing: $(cat "$WORK/program.h")"
bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/program" "$SOURCE" >"$WORK/build.log" 2>&1 || fail "no program: $(cat "$WORK/build.log")"
"$WORK/program" || fail "the program ends with $?"
echo "pymodule before declarations smoke OK: an export and a function after the block are kept"
