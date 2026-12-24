#!/usr/bin/env bash
# A `permission` that includes an effect covers it for a function handed over, also where both
# are declared in a module and named through it: Stage1 took the effect's two spellings, `Delivery`
# inside the module and `Late::Delivery` outside, for two effects, and refused the function.
#
# std's algorithms over arrays take a comparison that may stop the program, and keep their own
# indices in bounds, so a function that sorts or hashes text needs nothing unsafe.
#
# Usage: test/parity/effects_and_concurrency/effects/included_effects_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/included-effects.XXXXXX")"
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
    printf 'included effects smoke FAIL: %s: %s expected\n' "$name" "$words" >&2
    grep -v 'warning:' "$work/$name.out" | sed 's|.*/||' | head -3 >&2 || true
}

late='module Late:
    public:
        effect Delivery:
            def send(value: i64) -> void
        effect Refusal:
            def refuse(value: i64) -> void
        permission Receive:
            includes Delivery
        def deliver(value: i64) -> i64 can[Delivery]:
            Delivery.send(value)
            value
        def refused(value: i64) -> i64 can[Refusal]:
            Refusal.refuse(value)
            value
handler Sink() for Late::Delivery:
    def send(value: i64) -> void:
        pass
def offered() -> i64 can[Late::Receive]:
    can Late::Delivery as Late::Receive:
        can Late::Delivery with Sink():
            return Late::deliver(3)
def refusing() -> i64 can[Late::Receive, Late::Refusal]:
    offered() + Late::refused(4)
def then(status: i64, check: fn() -> i64 can[Late::Receive]) -> i64 can[Late::Receive]:
    check() if status == 0 else status
def taken(check: fn() -> i64 can[Late::Receive]) -> i64 can[Late::Receive]:
    check()'
judge argument "$late
def site() -> i64 can[Late::Receive]:
    taken(offered)" accepted
judge chained "$late
def site() -> i64 can[Late::Receive]:
    offered().then(offered).then(offered)" accepted
# The effect also reaches the function through a call of the module's own, which answers it.
answered="$late
module Planning:
    private:
        effect Feedback:
            def prior(index: i64) -> i64
        handler static Fixed(size: i64) for Feedback:
            def prior(index: i64) -> i64:
                size
        def asked() -> i64 can[Feedback]:
            Feedback.prior(1)
    public:
        permission Interaction:
            includes Feedback
        def simulated() -> i64 can[Interaction]:
            can Feedback as Interaction:
                can Feedback with Fixed(0):
                    asked()
def simulates() -> i64 can[Planning::Interaction]:
    Planning::simulated()
def planned(check: fn() -> i64 can[Planning::Interaction]) -> i64 can[Planning::Interaction]:
    check()"
judge through_a_call "$answered
def site() -> i64 can[Planning::Interaction]:
    planned(simulates)" accepted
judge through_a_call_not_included "$answered
def site() -> i64 can[Late::Receive]:
    taken(simulates)" 'argument 1 to "taken" expects fn() -> i64 can[Receive], got fn() -> i64 can['
judge not_included "$late
def site() -> i64 can[Late::Receive]:
    taken(refusing)" 'argument 1 to "taken" expects fn() -> i64 can[Receive], got fn() -> i64 can['

library='include "std:elisacore_runtime_prelude.elisa"
def stopping(left: i64, right: i64) -> bool can[Abort.Panic]:
    panic("unordered") if left == right
    left < right
def plain(left: i64, right: i64) -> bool:
    left < right
def storing(left: i64, right: i64) -> bool can[Memory.Allocate]:
    held: darray[i64] = [left, right]
    held[0] < held[1]
def taken(work: fn(mutable darray[i64]&) -> bool can[Abort.Panic]) -> i64:
    0'
for comparison in stopping plain; do
    judge "library_$comparison" "$library
def ordered(values: mutable darray[i64]&) -> bool can[Abort.Panic]:
    sort(values, $comparison)
    reverse(values)
    return false if not is_sorted(values, $comparison) or min_element(values, $comparison) == null
    return false if max_element(values, $comparison) == null or lower_bound(values, 3, $comparison) > 2
    binary_search(values, 3, $comparison) and ctx_hash_sview(\"text\") != 0
def site() -> i64:
    taken(ordered)" accepted
done
judge library_storing "$library
def site(values: mutable darray[i64]&) -> void can[Abort.Panic, Memory.Allocate]:
    sort(values, storing)" 'got fn(i64, i64) -> bool can[Memory]'

[[ "$failed" == 0 ]] || exit 1
echo 'included effects smoke OK'
