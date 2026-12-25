#!/usr/bin/env bash
# Two calls that go on in one list: the read of the first result is refused where it is certainly
# written over, and named by a warning where it may be. `-Wno-continued-list` turns the warning off.
#
# Usage: test/parity/ownership_and_borrowing/view_access/continued_lists_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/ownership_and_borrowing/continued_lists"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-continued-lists.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { cat "$WORK/out.txt" >&2; echo "continued lists smoke: $1" >&2; exit 1; }

# The lines and names of refused.elisa that are marked `# MARK NAME`.
marked() { grep -nE "# $1 [a-z]+\$" "$PROGRAMS/refused.elisa" | sed -E "s/^([0-9]+):.*# $1 ([a-z]+)\$/\1 \2/" | sort -n; }
# The lines and names that the compiler gives with SEVERITY before the message.
named() { sed -nE "s/^.*refused\.elisa:([0-9]+):[^ ]* $1\"([a-z]+)\" goes on in the list of .*/\1 \2/p" "$WORK/out.txt" | sort -n; }

marked loses >"$WORK/certain.txt"
marked 'may lose' >"$WORK/possible.txt"
"$STAGE1" -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 && fail "refused.elisa is accepted"
named '' | diff "$WORK/certain.txt" - >&2 || fail "other reads are refused than marked"
named 'warning: ' | diff "$WORK/possible.txt" - >&2 || fail "the warning names other reads than marked"
"$STAGE1" -Wno-continued-list -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 && fail "refused.elisa is accepted with -Wno-continued-list"
named '' | diff "$WORK/certain.txt" - >&2 || fail "-Wno-continued-list changes what is refused"
[ -z "$(named 'warning: ')" ] || fail "-Wno-continued-list leaves a warning"
"$STAGE1" -Werror=continued-list -emit check "$PROGRAMS/refused.elisa" >"$WORK/out.txt" 2>&1 && fail "refused.elisa is accepted with -Werror=continued-list"
named '' | diff <(sort -n "$WORK/certain.txt" "$WORK/possible.txt") - >&2 || fail "-Werror=continued-list refuses other reads than marked"

line_of() { grep -nF -m1 "$1" "$PROGRAMS/refused.elisa" | cut -d: -f1; }
first="$(line_of 'first: darray[u8] = digits(prefix, 12)')"
second="$(line_of 'second: darray[u8] = digits(prefix, 34)')"
grep -Eq "\"first\" goes on in the list of \"prefix\", which \"digits\" was given on line $first; \"digits\" at [^ ]*refused\.elisa:$second:[^ ]* goes on in the same list and writes over what \"first\" holds; clone\(\) the list for one of the two, \`prefix\.clone\(\)\`\$" "$WORK/out.txt" || fail "the error does not name both calls"

for level in O0 O2; do
  "$STAGE1" "-$level" -emit exe -o "$WORK/program" "$PROGRAMS/accepted.elisa" >"$WORK/out.txt" 2>&1 || fail "accepted.elisa is refused at $level"
  "$WORK/program" || fail "accepted.elisa gives a wrong answer at $level: $?"
done
"$STAGE1" -Werror=continued-list -emit check "$PROGRAMS/accepted.elisa" >"$WORK/out.txt" 2>&1 || fail "accepted.elisa is refused with -Werror=continued-list"
grep -q 'goes on in the list of' "$WORK/out.txt" && fail "a read is named that loses nothing"
echo "continued lists smoke: OK"
