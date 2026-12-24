#!/usr/bin/env bash
# What is not declared `mutable` is not changed, where the program asks for the rule with
# `-Wundeclared-change` or `-Werror=undeclared-change`: names and fields, however deep the change
# goes. Without the flag the rule is silent.
#
# Usage: test/parity/ownership_and_borrowing/view_access/undeclared_changes_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/ownership_and_borrowing/undeclared_changes"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-undeclared-changes.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { cat "$WORK/out.txt" >&2; echo "undeclared changes smoke: $1" >&2; exit 1; }

grep -nE '# changes [a-z]+(, [a-z]+)?$' "$PROGRAMS/refused.elisa" | sed -E 's/^([0-9]+):.*# changes ([a-z]+)(, [a-z]+)?$/\1 \2/' >"$WORK/expected.txt"
for level in warn error; do
  flag=-Wundeclared-change
  severity='warning: '
  [ "$level" = error ] && flag=-Werror=undeclared-change && severity=''
  "$STAGE1" "$flag" -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 && fail "refused.elisa is accepted"
  sed -nE "s/^.*refused\.elisa:([0-9]+):[^ ]* ${severity}cannot change \"([a-z]+)\".*/\1 \2/p" "$WORK/out.txt" | sort -un >"$WORK/found.txt"
  diff "$WORK/expected.txt" "$WORK/found.txt" >&2 || fail "$flag names other changes than marked"
done
cp "$WORK/out.txt" "$WORK/refusals.txt"
grep -Eq 'cannot change "room", which is declared on line 31 without `mutable`; write `room: mutable i64\[2\]` there$' "$WORK/out.txt" || fail "the error does not say where and how to declare the name"
grep -Eq 'cannot change "marks", a field of "Thing" that is not declared `mutable`, through a part of it; write ' "$WORK/out.txt" || fail "the error does not name the field's struct"

grep -Eq 'cannot change "scores", whose elements a call shares with a `mutable` parameter, which is declared on line ' "$WORK/out.txt" || fail "the error does not say that the elements are shared"
given="$(grep -nE '^def of_copies\(given' "$PROGRAMS/refused.elisa" | cut -d: -f1)"
grep -Eq "cannot change \"copy\", which shares its elements with \"given\", which is declared on line $given without \`mutable\`; write \`given: mutable darray\[i64\]\` there, or give the copy elements of its own, \`given\.clone\(\)\`\$" "$WORK/out.txt" || fail "the error does not say what a copy shares its elements with"
grep -Eq 'cannot change "books", which shares its elements with "books", a field of "Shelf" that is not declared `mutable`; write ' "$WORK/out.txt" || fail "the error does not name the field that a copy shares its elements with"
grep -Eq 'cannot change "sides": the pattern on line [0-9]+ gives it a value that is not `mutable`; change one of its own, `changed: mutable darray\[i64\] = sides\.clone\(\)`$' "$WORK/out.txt" || fail "the error advises a copy that shares its elements"

"$STAGE1" -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 && fail "refused.elisa is accepted without the flag"
grep -q 'cannot change' "$WORK/out.txt" && fail "the rule speaks without the flag"

# A change of a loop's element says whether it is lost with the copy or reaches the original.
for reach in 'lost:, as a copy: this change is lost and does not reach the original; to change ' 'reaches:, though this change reaches the original; to change '; do
  grep -nE "# changes [a-z]+, ${reach%%:*}\$" "$PROGRAMS/refused.elisa" | cut -d: -f1 >"$WORK/expected.txt"
  grep -F "${reach#*:}" "$WORK/refusals.txt" | sed -E 's/^.*refused\.elisa:([0-9]+):.*/\1/' | sort -un >"$WORK/found.txt"
  diff "$WORK/expected.txt" "$WORK/found.txt" >&2 || fail "the changes of loop elements called \"${reach%%:*}\" are others than marked"
done

# A build tells what it finds as well, not only a check.
for output in exe obj; do
  "$STAGE1" -Wundeclared-change -emit "$output" -o "$WORK/built" "$PROGRAMS/loop_element_copies.elisa" >"$WORK/out.txt" 2>&1 || fail "a warning refuses the build of an $output"
  grep -q 'warning: cannot change "row", which the loop on line ' "$WORK/out.txt" || fail "-emit $output does not print the warnings"
done

for level in O0 O2; do
  "$STAGE1" -Werror=undeclared-change "-$level" -emit exe -o "$WORK/program" "$PROGRAMS/accepted.elisa" >"$WORK/out.txt" 2>&1 || fail "accepted.elisa is refused at $level"
  "$WORK/program" || fail "accepted.elisa gives a wrong answer at $level"
  "$STAGE1" "-$level" -emit exe -o "$WORK/copies" "$PROGRAMS/loop_element_copies.elisa" >"$WORK/out.txt" 2>&1 || fail "loop_element_copies.elisa is refused at $level"
  "$WORK/copies" || fail "a change of a loop's element goes elsewhere than its refusal says at $level"
done
echo "undeclared changes smoke: OK"
