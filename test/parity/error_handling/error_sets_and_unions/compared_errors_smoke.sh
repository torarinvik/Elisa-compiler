#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `reason == member` and `!=` between an error caught from `error[Mishap, Trouble]` and an error of
# one of the two sets, on either side: a variant, a name, a call, an `if` or a `match` that chooses
# one. The larger set numbers its errors anew. A choice was declined, a name or a call ended the
# compiler with a memory fault, and a variant on the left gave invalid code.
#
# Usage: test/parity/error_handling/error_sets_and_unions/compared_errors_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/compared-errors.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "compared errors smoke FAIL: $*" >&2; exit 1; }
runs() {
    local level status
    for level in -O0 -O2; do
        "$ELISAC" "$level" -emit obj -o "$work/program.o" "$work/program.elisa" > "$work/log" 2>&1 || fail "$1 at $level: $(grep -v warning: "$work/log" | head -3)"
        cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program" -lm -lpthread 2> "$work/log" || fail "$1 does not link: $(head -3 "$work/log")"
        status=0; "$work/program" || status=$?
        [ "$status" = "$2" ] || fail "$1 at $level gives $status instead of $2"
    done
}
# compares NAME EXPECTED: the lines of the standard input give a bool from `reason` and `number`.
compares() {
    { cat "$work/start"; sed 's/^/            /'; cat "$work/end"; } > "$work/program.elisa"
    runs "$1" "$2"
}

cat > "$work/start" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error Mishap:
    Broken
    Bent

error Trouble:
    Late
    Lost

def fails(which: i64) -> i64 error[Mishap, Trouble]:
    raise Mishap.Broken if which == 1
    raise Trouble.Late if which == 2
    raise Trouble.Lost if which == 3
    0

def pick(number: i64) -> Trouble:
    Trouble.Lost if number > 0 else Trouble.Late

def compared(which: i64, number: i64) -> bool:
    catch fails(which):
        _: false
        error reason:
EOF
cat > "$work/end" <<'EOF'

def kind(which: i64, number: i64) -> i32:
    1 if compared(which, number) else 0

def main() -> i32:
    kind(1, 1) * 32 + kind(2, 1) * 16 + kind(3, 1) * 8 + kind(1, 0) * 4 + kind(2, 0) * 2 + kind(3, 0)
EOF
# `==` holds for (3, 1) and (2, 0): 8 + 2. `!=` holds for the other four.
for row in '== 10' '!= 53'; do
    operator=${row% *}; answer=${row#* }
    compares "a choice $operator" "$answer" <<< "reason $operator (Trouble.Lost if number > 0 else Trouble.Late)"
    compares "a choice on the left of $operator" "$answer" <<< "(Trouble.Lost if number > 0 else Trouble.Late) $operator reason"
    compares "a call $operator" "$answer" <<< "reason $operator pick(number)"
    compares "a call on the left of $operator" "$answer" <<< "pick(number) $operator reason"
    compares "a name $operator" "$answer" <<EOF
chosen = pick(number)
reason $operator chosen
EOF
    compares "a match $operator" "$answer" <<EOF
same: bool = reason $operator match number:
    1: Trouble.Lost
    _: Trouble.Late
same
EOF
done
compares 'a variant ==' 9 <<< 'reason == Trouble.Lost'
compares 'a variant on the left of ==' 9 <<< 'Trouble.Lost == reason'
compares 'a variant on the left of !=' 54 <<< 'Trouble.Lost != reason'

cat > "$work/program.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error Mishap:
    Bent(depth: i64, width: i32)
    Broken

error Trouble:
    Late(hours: i64)
    Lost

def fails(which: i64) -> i64 error[Trouble, Mishap]:
    raise Mishap.Bent(4, 5) if which == 1
    raise Trouble.Late(7) if which == 2
    raise Trouble.Lost if which == 3
    raise Mishap.Broken if which == 4
    0

def same(which: i64, wanted: Trouble) -> bool:
    catch fails(which):
        _: false
        error reason: reason == wanted

def bent(which: i64, depth: i64) -> bool:
    catch fails(which):
        _: false
        error reason: (Mishap.Bent(depth, 5) if depth > 0 else Mishap.Broken) == reason

def lost(which: i64) -> bool:
    catch fails(which):
        _: false
        error reason: reason != Trouble.Lost

def main() -> i32:
    return 1 if not same(2, Trouble.Late(7)) or same(2, Trouble.Late(8)) or same(2, Trouble.Lost)
    return 2 if not same(3, Trouble.Lost) or same(3, Trouble.Late(7)) or same(1, Trouble.Lost) or same(4, Trouble.Lost)
    return 3 if not bent(1, 4) or bent(1, 3) or bent(1, 0) or bent(2, 4)
    return 4 if not bent(4, 0) or bent(4, 4) or bent(3, 0)
    return 5 if lost(3) or not lost(1) or not lost(4)
    0
EOF
runs 'errors with fields' 0

echo "compared errors smoke OK"
