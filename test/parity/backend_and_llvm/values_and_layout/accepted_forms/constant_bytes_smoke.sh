#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `const DIGITS: u8[16] = "0123456789abcdef"`: a text of as many bytes as the array has. The check
# passed one of any length for any array, and the backend declined what read it. Now the check refuses
# a text of another length.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/accepted_forms/constant_bytes_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/constant-bytes.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "constant bytes smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
const HEXADECIMAL: u8[16] = "0123456789abcdef"
const ESCAPED: u8[4] = "a\n\x41\0"

global held: mutable u8[3] = "xyz"

module Letters:
    public:
        const VOWELS: u8[5] = "aeiou"

def digit(value: u8) -> u8 can[Abort.Panic]:
    HEXADECIMAL[value & 15]

def main() -> i32 can[Global]:
    can Abort.Panic, Global{Read,Write}:
        return 1 if digit(10) != 97 or digit(255) != 102 or digit(3) != 51
        return 2 if ESCAPED[1] != 10 or ESCAPED[2] != 65 or ESCAPED[3] != 0
        return 3 if Letters::VOWELS[4] != 117
        held[1] <- 65
        return 4 if held[0] != 120 or held[1] != 65
        total: i64 = for letter in HEXADECIMAL |sum: i64 = 0| -> sum:
            sum <- sum + letter.i64()
        0 if total == 1122 else 5
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/u8.16. = /u8[15] = /' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted a text longer than its array"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for a text longer than its array"
echo "constant bytes smoke OK: read at O0/O2"
