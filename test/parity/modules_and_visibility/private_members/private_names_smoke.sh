#!/usr/bin/env bash
# What stands in a module's private section is reached only inside that module: not as a method,
# through a relative path or an export, nor from inside any expression or declaration. A program's
# own function of the same name is what its calls mean.
#
# Usage: test/parity/modules_and_visibility/private_members/private_names_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/modules_and_visibility/private_names"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-private-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { cat "$WORK/out.txt" >&2; echo "private names smoke: $1" >&2; failures=$((failures + 1)); }

for source in "$PROGRAMS"/*/*.elisa; do
  name="$(basename "$source" .elisa)"
  if [[ "$name" == *.neg ]]; then
    # The first line names what must be refused, as `# refused: Vault.SECRET`.
    hidden="$(sed -n '1s/^# refused: //p' "$source")"
    if "$STAGE1" -emit check "$source" >"$WORK/out.txt" 2>&1; then
      fail "$name is accepted"
    elif ! grep -Fq "\"$hidden\" is private to module \"${hidden%.*}\"" "$WORK/out.txt"; then
      fail "$name is refused for another reason"
    fi
    continue
  fi
  for level in O0 O2; do
    if ! "$STAGE1" "-$level" -emit exe -o "$WORK/program" "$source" >"$WORK/out.txt" 2>&1; then
      fail "$name is refused at $level"
    elif ! "$WORK/program"; then
      fail "$name gives a wrong answer at $level"
    fi
  done
done
[[ "$failures" -eq 0 ]] || { echo "private names smoke: $failures failed" >&2; exit 1; }
echo "private names smoke: OK"
