#!/usr/bin/env bash
# The type of an enum's payload is the one its declaration names, `Outer::Kept`, whatever type
# of that last name the program has of its own.
#
# Usage: test/parity/modules_and_visibility/names_and_imports/payload_type_names_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/modules_and_visibility/payload_type_names"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-payload-type-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { cat "$WORK/out.txt" >&2; echo "payload type names smoke: $1" >&2; exit 1; }

for level in O0 O2; do
  "$STAGE1" "-$level" -emit exe -o "$WORK/program" "$PROGRAMS/payload_of_another_module.elisa" >"$WORK/out.txt" 2>&1 || fail "the module's struct is refused at $level"
  "$WORK/program" || fail "wrong answer at $level"
done
for name in own_type_for_payload own_type_for_label; do
  ! "$STAGE1" -emit check "$PROGRAMS/$name.neg.elisa" >"$WORK/out.txt" 2>&1 || fail "$name is accepted"
  grep -Fq 'argument 1 to "Picked" expects Outer.Kept, got Kept' "$WORK/out.txt" || fail "$name is refused for another reason"
done
echo "payload type names smoke: OK"
