#!/usr/bin/env bash
# A value block that ends in a `static if` has the last value of the branch that the target takes.
# The program ends with the number of the first wrong step. Without a `static else`, and where an
# arm gives no value for another reason, the program is refused.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/static_if_value.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-static-if-value.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "static if value smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; fail "no program at $level"; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || fail "exit $status at $level"
done

# refused NAME MESSAGE: the function `chosen` on standard input is refused with MESSAGE.
refused() {
    { cat; printf '\ndef main() -> i32:\n    chosen(2).i32()\n'; } > "$WORK/$1.elisa"
    if bash "$STAGE1" -emit check "$WORK/$1.elisa" > "$WORK/$1.log" 2>&1; then
        fail "$1 is accepted"
    fi
    grep -qF -- "$2" "$WORK/$1.log" || { cat "$WORK/$1.log" >&2; fail "$1 is refused with another message"; }
}

ELSE='an `if` used as a value must have a final `else`'
ARM='match expression arm must end with an expression'
END='may fall through without returning a value'

# Without a `static else` each is refused as an `if` without `else` is in its place, whether the
# target takes the branch or not.
for system in ELISA_TARGET_OS_WINDOWS ELISA_TARGET_OS_POSIX; do
    refused "arm_$system" "$ARM" <<ELISA
def chosen(count: i64) -> i64:
    found: i64 = match count:
        2:
            static if $system:
                7
        _: 3
    found
ELISA
    refused "block_$system" "$ELSE" <<ELISA
def chosen(count: i64) -> i64:
    found: i64 =
        static if $system:
            count
    found
ELISA
    refused "branch_$system" "$ELSE" <<ELISA
def chosen(count: i64) -> i64:
    found: i64 =
        if count > 1:
            static if $system:
                count
        else:
            3
    found
ELISA
    refused "function_$system" "$END" <<ELISA
def chosen(count: i64) -> i64:
    static if $system:
        count
ELISA
    refused "catch_$system" "$ARM" <<ELISA
error Refusal:
    Wrong

def limited(count: i64) -> i64 error[Refusal]:
    raise Refusal.Wrong if count > 1
    count

def chosen(count: i64) -> i64:
    found: i64 = catch limited(count):
        value: value
        Refusal.Wrong:
            static if $system:
                count
    found
ELISA
done
refused value_of_another_type 'expects i64' <<'ELISA'
def chosen(count: i64) -> i64:
    found: i64 =
        static if ELISA_TARGET_OS_POSIX:
            "seven"
        static else:
            count
    found
ELISA
refused assignment_in_an_arm "$ARM" <<'ELISA'
def chosen(count: i64) -> i64:
    other: mutable i64 = 0
    found: i64 = match count:
        2:
            other <- 3
        _: 3
    found + other
ELISA
refused declaration_in_an_arm "$ARM" <<'ELISA'
def chosen(count: i64) -> i64:
    return match count:
        2:
            other: i64 = 5
        _: 3
ELISA
refused if_without_else_in_an_arm "$ARM" <<'ELISA'
def chosen(count: i64) -> i64:
    found: i64 = match count:
        2:
            if count > 0:
                7
        _: 3
    found
ELISA
echo "static if value smoke OK"
