#!/usr/bin/env bash
# No script of the test tree states something that cannot fail: a `[[ ]]` that stands alone, or
# a command whose result `!` inverts. See assertions.sh for what to write instead.
# The search is tried first on lines that it must and must not find, and must_fail and
# failed_here on commands that must and must not end a check.
# gate-product: none
# gate-reporter: none
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/assertions.sh"
SEARCH="$REPO_ROOT/test/parity/gate_qualification/bare_assertions.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-bare-assertions.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# Every line that ends in `# FIND` must be found, and no other.
cat > "$WORK/lines.sh" <<'SCRIPT'
[[ "$a" == b ]] # FIND
  (( a == 1 )) # FIND
! grep -q "a; b" file # FIND
[[ "$a" == b && "$c" == *'; '* ]] # FIND
if true; then ! grep -q x file; fi # FIND
for a in 1 2; do [[ "$a" == 1 ]]; done # FIND
case "$a" in
  one | two) ! grep -q x file ;; # FIND
  (three) [[ "$a" == b ]] ;; # FIND
esac
grep -q x <<'WORD' || exit 1
[[ "$a" == b ]]
! grep -q x file
WORD
echo "$a" <<< "$b"
! grep -q x file # FIND
[[ "$a" == b ]] || exit 1
[[ "$a" == b ]] ||
  exit 1
! grep -q x file || exit 1
(( a += 1 ))
(( a++ ))
# ! grep -q x file
echo '[[ a ]]; ! grep' "x; [[ b ]]"
if ! grep -q x file; then echo a; fi
while
  ! grep -q x file
do echo a; done
is_one() { [[ "$1" == 1 ]]; }
is_two() {
  if [[ -n "$1" ]]; then
    [[ "$1" == 2 ]]
  else
    ! grep -q 2 file
  fi
}
[[ "$a" == b ]]
SCRIPT
grep -n '# FIND$' "$WORK/lines.sh" | cut -d: -f1 > "$WORK/expected"
status=0
python3 "$SEARCH" "$WORK/lines.sh" > "$WORK/found" 2> "$WORK/count" || status=$?
[[ "$status" -eq 1 ]] || failed_here
cut -d: -f2 "$WORK/found" | diff "$WORK/expected" - || failed_here
must_fail python3 "$SEARCH" "$WORK/no_such_folder" 2> "$WORK/count"

# ends WANTED COMMAND...: whether the command ends a check, as 1 or 0.
ends() {
  local wanted="$1" ended=0
  shift
  bash -c 'set -euo pipefail; source "$1"; shift; "$@"' check "$REPO_ROOT/test/parity/shared/assertions.sh" "$@" \
    > "$WORK/said" 2>&1 || ended=1
  [[ "$ended" -eq "$wanted" ]] || { echo "bare assertions smoke FAIL: ended=$ended for: $*" >&2; cat "$WORK/said" >&2; exit 1; }
}
ends 0 must_fail false
ends 1 must_fail true
ends 1 must_fail no_such_command_anywhere
ends 0 must_fail grep -q 'no such text' "$WORK/lines.sh"
ends 1 must_fail grep -q FIND "$WORK/lines.sh"
ends 1 must_fail grep -q FIND "$WORK/no_such_file"
ends 1 failed_here

python3 "$SEARCH" "$REPO_ROOT/test" "$REPO_ROOT/scripts" || {
  echo 'bare assertions smoke FAIL: write `|| failed_here` or must_fail (test/parity/shared/assertions.sh)' >&2
  exit 1
}
echo 'bare assertions smoke OK: every assertion of the test scripts can fail'
