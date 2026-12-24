#!/usr/bin/env bash
# A public declaration may not show a type that is private to its module, where the program asks
# for the rule with `-Wprivate-in-public` or `-Werror=private-in-public`. The error stands at the
# type, names the declaration and the module, and says where the type is declared.
#
# Usage: test/parity/modules_and_visibility/public_signatures/shown_private_types_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/modules_and_visibility/shown_private_types"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-shown-private-types.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { cat "$WORK/out.txt" >&2; echo "shown private types smoke: $1" >&2; exit 1; }

for name in refused exported; do
  source="$PROGRAMS/$name.elisa"
  "$STAGE1" -Werror=private-in-public -emit check "$source" >"$WORK/out.txt" 2>&1 && fail "$name.elisa is accepted"
  grep -nE '# shows [A-Za-z]+$' "$source" | sed -E 's/^([0-9]+):.*# shows ([A-Za-z]+)$/\1 \2/' >"$WORK/expected.txt"
  sed -nE "s|^.*/$name\.elisa:([0-9]+):[^ ]* .* shows \"([A-Za-z]+)\", which is private.*|\1 \2|p" "$WORK/out.txt" | sort -un >"$WORK/found.txt"
  diff "$WORK/expected.txt" "$WORK/found.txt" >&2 || fail "$name.elisa: other declarations are refused than marked"
done

"$STAGE1" -Werror=private-in-public -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 || true
grep -Eq 'signature\.inc:1:.*public function "by_included_file" shows "Price"' "$WORK/out.txt" || fail "a function of an included file is accepted"
grep -Eq 'public function "by_result" shows "Price", which is private to module "Shop" \(declared at .*refused\.elisa:11:[0-9]+-[0-9]+\); make "by_result" private too, or make "Price" public, for example as a struct with private fields$' "$WORK/out.txt" ||
  fail "the error does not tell the declaration, the type's place and the ways out"
grep -Eq 'public field "Shelf\.price" shows "Price"' "$WORK/out.txt" || fail "the error does not name the field"

# Without the flag the rule is silent, and `-W` only warns.
"$STAGE1" -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 || fail "refused.elisa is refused without the flag"
grep -q 'is private to module' "$WORK/out.txt" && fail "the rule speaks without the flag"
"$STAGE1" -W private-in-public -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 || fail "a warning refuses the program"
grep -q 'warning: public function "by_result" shows "Price"' "$WORK/out.txt" || fail "-W private-in-public does not warn"
for output in exe obj; do
  "$STAGE1" -Wprivate-in-public -emit "$output" -o "$WORK/built" "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 || fail "a warning refuses the build of an $output"
  grep -q 'warning: public function "by_result" shows "Price"' "$WORK/out.txt" || fail "-emit $output does not print the warnings"
done

for level in O0 O2; do
  "$STAGE1" -Werror=private-in-public "-$level" -emit exe -o "$WORK/program" "$PROGRAMS/accepted.elisa" >"$WORK/out.txt" 2>&1 || fail "accepted.elisa is refused at $level"
  "$WORK/program" || fail "accepted.elisa gives a wrong answer at $level"
done
echo "shown private types smoke: OK"
