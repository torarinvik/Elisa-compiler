#!/usr/bin/env bash
# An `include` inside a module declares the file's names in that module, with the visibility of
# the section it stands in, and no file is included in two modules.
#
# Usage: test/parity/modules_and_visibility/names_and_imports/included_in_module_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/modules_and_visibility/included_in_module"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-included-in-module.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { cat "$WORK/out.txt" >&2; echo "included in module smoke: $1" >&2; exit 1; }

for source in "$PROGRAMS"/*.elisa; do
  name="$(basename "$source" .elisa)"
  if [[ "$name" == *.neg ]]; then
    # The first line holds what the refusal says, after `# refused: `.
    refusal="$(sed -n '1s/^# refused: //p' "$source")"
    ! "$STAGE1" -emit check "$source" >"$WORK/out.txt" 2>&1 || fail "$name is accepted"
    grep -Fq "$refusal" "$WORK/out.txt" || fail "$name is refused for another reason"
    continue
  fi
  for level in O0 O2; do
    "$STAGE1" "-$level" -emit exe -o "$WORK/program" "$source" >"$WORK/out.txt" 2>&1 || fail "$name is refused at $level"
    "$WORK/program" || fail "$name gives a wrong answer at $level"
  done
done
echo "included in module smoke: OK"
