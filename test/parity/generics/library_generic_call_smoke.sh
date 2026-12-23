#!/usr/bin/env bash
# A call that a generic function of the standard library takes as it is, and the program's own
# function of that name after converting a number, is refused with the place of both and a way to
# call either. Both ways, and the calls that are not refused, run the function that they name.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/functions_and_calls/overloads_and_arguments/library_generic_call.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-library-generic.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() {
    printf 'library generic call: %s\n' "$1" >&2
    [[ $# -lt 2 ]] || cat "$2" >&2
    exit 1
}

if bash "$STAGE1" -emit check "$FIXTURE" > "$WORK/refused.log" 2>&1; then
    fail "the ambiguous call was accepted"
fi
grep -Fq 'call of "flags_mask" runs the generic function at ' "$WORK/refused.log" || fail "no message" "$WORK/refused.log"
grep -Eq 'collections_inline_vec_flags.elisa:[0-9]+, which takes the arguments as they are' "$WORK/refused.log" || fail "the library's function has no place" "$WORK/refused.log"
grep -Eq 'library_generic_call.elisa:5, which would convert argument 1 from i64 to usize' "$WORK/refused.log" || fail "the program's function has no place" "$WORK/refused.log"
grep -Fq 'write "argument.usize()" to call that one, or "flags_mask[type](...)" to call the generic one' "$WORK/refused.log" || fail "no way out is named" "$WORK/refused.log"
[[ "$(grep -c 'runs the generic function' "$WORK/refused.log")" == 1 ]] || fail "another call was refused too" "$WORK/refused.log"

sed 's/ flags_mask(signed) # refused/ 0/' "$FIXTURE" > "$WORK/accepted.elisa"
for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/accepted" "$WORK/accepted.elisa" > "$WORK/build.log" 2>&1 || fail "the other calls do not build at $level" "$WORK/build.log"
    status=0
    "$WORK/accepted" || status=$?
    [[ "$status" == 0 ]] || fail "exit $status at $level"
done
echo "library generic call smoke OK"
