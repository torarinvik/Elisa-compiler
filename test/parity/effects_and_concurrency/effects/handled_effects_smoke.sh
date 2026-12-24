#!/usr/bin/env bash
# A function that installs a handler for an effect does not need the effect of whoever it is
# called by, and fits a place whose type does not name it. Stage1 refused it where a function
# called under the handler only declares the effect, and where the clause of a second handler asks
# for the effect. A call outside the handler's block still brings the effect out, and so does the
# clause of a handler that no other handler serves.
#
# Usage: test/parity/effects_and_concurrency/effects/handled_effects_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/handled-effects.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failed=0

# Holds the program NAME, BODY, to `accepted`, or to a refusal with WORDS.
judge() {
    local name="$1" body="$2" words="$3" taken=yes
    printf '%s\n' "$body" > "$work/$name.elisa"
    ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/$name.elisa" > "$work/$name.out" 2>&1 || taken=no
    if [[ "$words" == accepted ]]; then
        [[ "$taken" == yes ]] && return
    elif [[ "$taken" == no ]] && grep -v 'warning:' "$work/$name.out" | grep -Fq "$words"; then
        return
    fi
    failed=$((failed + 1))
    printf 'handled effects smoke FAIL: %s: %s expected\n' "$name" "$words" >&2
    grep -v 'warning:' "$work/$name.out" | sed 's|.*/||' | head -3 >&2 || true
}

worths='effect Worths:
    def answer(recorded: i64) -> i64
'
handlers='effect Books:
    def held(place: i64) -> i64
handler static Recorded for Worths:
    def answer(recorded: i64) -> i64:
        recorded
handler static Program(first: i64) for Books:
    def held(place: i64) -> i64 can[Worths]:
        Worths.answer(first + place)
def idle(value: i64) -> i64 can[Worths, Abort.Panic]:
    value
def decided(value: i64) -> i64 can[Worths, Abort.Panic]:
    can Books with Program(value):
        return Books.held(0)
'
place='
def run(check: fn() -> i64 can[Abort.Panic]) -> i64 can[Abort.Panic]:
    check()
def main() -> i32 can[Abort.Panic]:
    given: i64 = run(checked)
    given.i32()'
needs='got fn() -> i64 can[Abort, Worths]'

judge declared_only "$worths$handlers"'def checked() -> i64 can[Abort.Panic]:
    can Worths with Recorded():
        return idle(1)'"$place" accepted
judge clause_asks "$worths$handlers"'def checked() -> i64 can[Abort.Panic]:
    can Worths with Recorded():
        return decided(1)'"$place" accepted
judge both_installed "$worths$handlers"'def checked() -> i64 can[Abort.Panic]:
    can Worths with Recorded():
        can Books with Program(1):
            return Books.held(0)'"$place" accepted
judge declared_later "$handlers$worths"'def checked() -> i64 can[Abort.Panic]:
    can Worths with Recorded():
        can Books with Program(1):
            return Books.held(0) + idle(1)'"$place" accepted
judge through_module "module Kept:
    public:
$(printf '%s' "$worths$handlers" | sed 's/^/        /')
"'def checked() -> i64 can[Abort.Panic]:
    can Kept::Worths with Kept::Recorded():
        return Kept::decided(1) + Kept::idle(1)'"$place" accepted
judge through_function "$worths$handlers"'def served() -> i64 can[Abort.Panic]:
    can Worths with Recorded():
        return decided(1)
def checked() -> i64 can[Abort.Panic]:
    served()'"$place" accepted

judge outside_block "$worths$handlers"'def checked() -> i64 can[Worths, Abort.Panic]:
    can Worths with Recorded():
        return idle(1) if idle(1) == 1
    idle(2)'"$place" "$needs"
judge other_handler "$worths$handlers"'def checked() -> i64 can[Worths, Abort.Panic]:
    can Books with Program(1):
        return idle(1)'"$place" "$needs"
judge clause_unserved "$worths$handlers"'def checked() -> i64 can[Worths, Abort.Panic]:
    can Books with Program(1):
        return Books.held(0)'"$place" "$needs"
judge forwarding_handler "$worths$handlers"'handler static Doubled for Worths:
    def answer(recorded: i64) -> i64 can[Worths]:
        2 * Worths.answer(recorded)
def asked(value: i64) -> i64 can[Worths, Abort.Panic]:
    Worths.answer(value)
def checked() -> i64 can[Worths, Abort.Panic]:
    can Worths with Doubled():
        return asked(1)'"$place" "$needs"
judge other_module "$worths$handlers"'module Kept:
    public:
        effect Worths:
            def answer(recorded: i64) -> i64
        def idle(value: i64) -> i64 can[Worths, Abort.Panic]:
            value
def checked() -> i64 can[Kept::Worths, Abort.Panic]:
    can Worths with Recorded():
        return Kept::idle(1)'"$place" 'argument 1 to "run"'
judge other_module_extern "$worths$handlers"'module Kept:
    public:
        effect Worths:
            def answer(recorded: i64) -> i64
        extern def outer_idle(value: i64) -> i64 can[Worths, Abort.Panic]
def checked() -> i64 can[Kept::Worths, Abort.Panic]:
    can Worths with Recorded():
        return Kept::outer_idle(1)'"$place" 'argument 1 to "run"'

# The value is right too.
printf '%s\n' "$worths$handlers"'def checked() -> i64 can[Abort.Panic]:
    can Worths with Recorded():
        return decided(5) + idle(2)'"$place" > "$work/runs.elisa"
if "$ELISAC" -emit exe -o "$work/runs" "$work/runs.elisa" > "$work/runs.out" 2>&1; then
    result=0
    "$work/runs" || result=$?
    [[ "$result" -eq 7 ]] || { echo "handled effects smoke FAIL: runs: 7 expected, got $result" >&2; failed=$((failed + 1)); }
else
    echo "handled effects smoke FAIL: runs: does not build" >&2
    grep -v 'warning:' "$work/runs.out" | sed 's|.*/||' | head -3 >&2 || true
    failed=$((failed + 1))
fi

[[ "$failed" -eq 0 ]] || { echo "handled effects smoke: $failed FAILED" >&2; exit 1; }
echo "handled effects smoke passed"
