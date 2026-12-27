#!/usr/bin/env bash
# A `dstr` is a `darray[u8]` by another name in every check, a written text starts one, and a loop
# over a written text goes over the zero bytes in it. What is no text is refused as before.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/scripts/platform.sh"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/code_generation/texts/growable_text.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-growable-text.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "growable_text_smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    "$STAGE1" "$level" -emit exe -o "$WORK/program" "$SOURCE" >"$WORK/build.out" 2>&1 || fail "$level did not build: $(cat "$WORK/build.out")"
    "$WORK/program" || fail "check $? did not hold at $level"
done

# refused NAME WHY: the program from the standard input is refused, and says WHY.
refused() {
    cat > "$WORK/$1.elisa"
    if "$STAGE1" -emit exe -o "$WORK/$1" "$WORK/$1.elisa" >"$WORK/$1.out" 2>&1; then fail "$1 was accepted"; fi
    grep -Fq -- "$2" "$WORK/$1.out" || fail "$1 was refused otherwise: $(cat "$WORK/$1.out")"
}

refused other_element 'expects darray[i32]' <<'ELISA'
def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    numbers: darray[i32] = "abc"
    numbers.len.i64()
ELISA
refused number 'expects darray[u8]' <<'ELISA'
def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    text: dstr = 5
    text.len.i64()
ELISA
refused no_protocol 'does not satisfy required interface fact "Weighed"' <<'ELISA'
protocol Weighed:
    def weight(self: Self) -> i64
impl Weighed for i64:
    def weight(self: i64) -> i64:
        self
def weighed[Value: Weighed](value: Value) -> i64:
    value.weight()
def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    text: dstr = "abc"
    weighed(text)
ELISA
echo "growable text smoke OK"
