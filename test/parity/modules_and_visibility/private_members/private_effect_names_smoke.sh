#!/usr/bin/env bash
# A private effect is found only inside its module: outside it hides no enum and no effect of the
# same name, and its bare name means nothing.
#
# Usage: test/parity/modules_and_visibility/private_members/private_effect_names_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/modules_and_visibility/private_effects"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-private-effects.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "private effect names smoke: $1" >&2; exit 1; }

for source in "$PROGRAMS"/*.elisa; do
  name="$(basename "$source" .elisa)"
  if [[ "$name" == *.neg ]]; then
    if "$STAGE1" -emit check "$source" >"$WORK/out.txt" 2>&1; then
      fail "$name is accepted"
    fi
    grep -q 'undefined identifier "Sizes"' "$WORK/out.txt" || { cat "$WORK/out.txt" >&2; fail "$name is refused for another reason"; }
    continue
  fi
  for level in O0 O2; do
    "$STAGE1" "-$level" -emit exe -o "$WORK/program" "$source" >"$WORK/out.txt" 2>&1 || {
      cat "$WORK/out.txt" >&2
      fail "$name is refused at $level"
    }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" -eq 0 ]] || fail "$name answers $status at $level"
  done
done
echo "private effect names smoke: OK"
