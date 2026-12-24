#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A text given to one of several functions of a name. Written in the call it goes to the function
# that takes it most directly, never to one that takes a number: `size("abcd")` beside a
# `size(number: i64)` was declined. The name of a written text is a `static u8&`, which is no
# `sview`: the call is refused by the check, also beside the generic functions of the library. It
# used to reach the backend, which gave invalid LLVM IR. So did a text from `rev` or from a tuple,
# and a `sview` from a loop given for a `cstr`.
#
# Usage: test/parity/semantic_analysis/types_of_names/texts_for_several_functions_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/texts-for-several.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "texts for several functions smoke FAIL: $*" >&2; exit 1; }

# The types of two functions, and which of them the text written in the call goes to.
while IFS='|' read -r first second chosen; do
    cat > "$work/chosen.elisa" <<EOF
include "std:elisacore_runtime_prelude.elisa"

def size(first: $first) -> i32: 1

def size(second: $second) -> i32: 2

def main() -> i32: size("abcd")
EOF
    "$ELISAC" -emit obj -o "$work/chosen.o" "$work/chosen.elisa" > "$work/log" 2>&1 || fail "$first and $second: $(grep -v warning: "$work/log" | head -2)"
    cc $ELISA_LINK_EXE_FLAGS "$work/chosen.o" "$RUNTIME" -o "$work/chosen" -lm -lpthread
    status=0; "$work/chosen" || status=$?
    [ "$status" = "$chosen" ] || fail "of $first and $second, function $status is called instead of $chosen"
done <<'EOF'
sview|i64|1
i64|sview|2
sview|bool|1
u8&|usize|1
cstr|i64|1
sview|u8&|2
u8&|sview|1
sview|view[u8]|2
view[u8]|sview|1
sview|cstr|2
EOF

cat > "$work/refused.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"
include "std:collections.elisa"

def size(text: sview) -> i64: text.len.i64()

def size(number: i64) -> i64: number

def count(text: sview) -> i64: text.len.i64()

def width(text: sview) -> i64: text.len.i64()

def named() -> i64:
    text = "abcd"
    size(text)                                          # refused

def listed() -> i64:
    for text in ["a", "b"] |total: i64 = 0| -> total:
        total <- total + size(text)                     # refused

def beside_the_library() -> i64:
    for text in ["a", "b"] |total: i64 = 0| -> total:
        total <- total + count(text)                    # refused

def reversed() -> i64:
    for text in rev(["a", "b"]) |total: i64 = 0| -> total:
        total <- total + width(text)                    # refused

def in_tuples() -> i64:
    for text, number in [("a", 1), ("b", 2)] |total: i64 = 0| -> total:
        total <- total + width(text) + number           # refused

def of_a_cstr(given: cstr) -> i64: size(given)          # refused

def typed() -> i64:
    texts: sview[2] = ["a", "b"]
    for text in texts |total: i64 = 0| -> total:
        total <- total + size(text) + count(text)

def main() -> i32: typed().i32()
EOF
# The library has a generic `bits` for its `Flags[T]&`, which no number is.
cat > "$work/numbers.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

def bits(value: u32) -> i64: 1

def bits(value: u64) -> i64: 2

def called(small: i32) -> i64: bits(small)              # refused

def as_a_method(small: i32) -> i64: small.bits()        # refused

def in_a_chain(small: i32) -> i32: small.bits().i32()   # refused

def held(small: u8) -> i64: small.bits() + bits(small)

def main() -> i32: held(2).i32()
EOF
if "$ELISAC" -emit check "$work/numbers.elisa" > "$work/log" 2>&1; then fail "a number that no function takes is accepted"; fi
sed -nE 's/.*numbers\.elisa:([0-9]+):.*no version of "bits" takes these arguments without changing a number.*/\1/p' "$work/log" | sort -n > "$work/lines"
grep -n '# refused$' "$work/numbers.elisa" | cut -d: -f1 | diff - "$work/lines" >&2 || fail "numbers: other lines are refused: $(grep -v warning: "$work/log")"

cat > "$work/ended.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error Bad:
    No

module Paths:
    public:
        def first(path: cstr) -> u8 error[Bad]:
            raise Bad.No if path[0] == 0
            path[0]

        def second(path: cstr) -> u8: path[1]

struct Named:
    text: sview

def fallible() -> i32 error[Bad]:
    texts: sview[2] = ["ab", "cd"]
    for text in texts |sum: i32 = 0| -> sum:
        sum <- sum + (try Paths::first(text)).i32()     # refused

def plain() -> i32:
    texts: sview[2] = ["ab", "cd"]
    for text in texts |sum: i32 = 0| -> sum:
        sum <- sum + Paths::second(text).i32()          # refused

def of_a_field(named: Named) -> i32: Paths::second(named.text).i32()     # refused

def in_place() -> i32: Paths::second("ab").i32()

def of_a_cstr(path: cstr) -> i32: Paths::second(path).i32()

def main() -> i32: in_place()
EOF
if "$ELISAC" -emit check "$work/ended.elisa" > "$work/log" 2>&1; then fail "a sview is accepted for a cstr"; fi
sed -nE 's/.*ended\.elisa:([0-9]+):.*argument 1 to "[A-Za-z.]+" expects cstr, got sview.*/\1/p' "$work/log" | sort -n > "$work/lines"
grep -n '# refused$' "$work/ended.elisa" | cut -d: -f1 | diff - "$work/lines" >&2 || fail "a sview for a cstr: other lines are refused: $(grep -v warning: "$work/log")"

if "$ELISAC" -emit check "$work/refused.elisa" > "$work/log" 2>&1; then fail "a text of another type is accepted"; fi
sed -nE 's/.*refused\.elisa:([0-9]+):.*argument 1 to "[a-z]+" expects sview, got (static u8&|cstr).*/\1/p' "$work/log" | sort -n > "$work/lines"
grep -n '# refused$' "$work/refused.elisa" | cut -d: -f1 | diff - "$work/lines" >&2 || fail "other lines are refused: $(grep -v warning: "$work/log")"
sed 's/^\( *\).*# refused$/\10/; s/^def of_a_cstr.*/def of_a_cstr(given: cstr) -> i64: 0/; s/^0$/0/' "$work/refused.elisa" > "$work/accepted.elisa"
"$ELISAC" -emit check "$work/accepted.elisa" > "$work/log" 2>&1 || fail "the rest is refused: $(grep -v warning: "$work/log" | head -3)"

echo "texts for several functions smoke OK"
