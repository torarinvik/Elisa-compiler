#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A text given to one of several functions of a name. Written in the call it goes to the `sview`,
# which keeps its length, then to the `view[u8]`, the `cstr` and the `u8&`, never to a function that
# takes a number: `size("abcd")` beside a `size(number: i64)` was declined. Stage0 has another order
# (docs/compiler/stage1_scope.md); its answers are held here where ELISACORE_BIN names it. The name of a written text is a `static u8&`, which is no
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
EOF

# Each pair of the types for texts, in both orders: the function that is called, and Stage0's.
pairs='sview|view[u8]|1|2
view[u8]|sview|2|1
sview|cstr|1|1
cstr|sview|2|1
sview|u8&|1|2
u8&|sview|2|1
view[u8]|cstr|1|1
cstr|view[u8]|2|2
view[u8]|u8&|1|1
u8&|view[u8]|2|1
cstr|u8&|1|2
u8&|cstr|2|1'
{
    echo 'include "std:elisacore_runtime_prelude.elisa"'
    number=0
    while IFS='|' read -r first second chosen _; do
        number=$((number + 1))
        cat <<EOF

def size_$number(text: $first) -> i32: 1

def size_$number(text: $second) -> i32: 2

def sized_$number[T](value: T&, text: $first) -> i32: 1

def sized_$number[T](value: T&, text: $second) -> i32: 2

def check_$number(flag: bool) -> i32:
    return 1 if size_$number("abcd") != $chosen
    return 2 if size_$number(("abcd")) != $chosen
    return 3 if size_$number("abcd" if flag else "ef") != $chosen
    return 4 if "abcd".size_$number() != $chosen
    return 5 if size_$number(text: "abcd") != $chosen
    return 6 if sized_$number(&flag, "abcd") != $chosen
    return 7 if sized_$number(&flag, text: "abcd") != $chosen
EOF
        # A variable goes to the function for its own type.
        for held in "$first|1" "$second|2"; do
            case "${held%|*}" in
                cstr | sview) printf '    %s_text: %s = "abcd"\n    return 8 if size_%s(%s_text) != %s\n' "${held%|*}" "${held%|*}" "$number" "${held%|*}" "${held#*|}" ;;
            esac
        done
        echo '    0'
    done <<< "$pairs"
    printf '\ndef main() -> i32:\n'
    for place in $(seq "$number"); do printf '    return %s + check_%s(true) if check_%s(true) != 0\n' "$((place * 10))" "$place" "$place"; done
    echo '    0'
} > "$work/pairs.elisa"
for level in 0 2; do
    "$ELISAC" -emit obj "-O$level" -o "$work/pairs.o" "$work/pairs.elisa" > "$work/log" 2>&1 || fail "the pairs do not build at -O$level: $(grep -v warning: "$work/log" | head -3)"
    cc $ELISA_LINK_EXE_FLAGS "$work/pairs.o" "$RUNTIME" -o "$work/pairs" -lm -lpthread
    status=0; "$work/pairs" || status=$?
    [ "$status" = 0 ] || fail "at -O$level pair $((status / 10)) calls the wrong function in check $((status % 10)): $(sed -n "$((status / 10))p" <<< "$pairs")"
done

if [ -n "${ELISACORE_BIN:-}" ]; then
    {
        echo 'include "std:elisacore_runtime_prelude.elisa"'
        number=0
        while IFS='|' read -r first second _ _; do
            number=$((number + 1))
            printf '\ndef size_%s(text: %s) -> i32: 1\n\ndef size_%s(text: %s) -> i32: 2\n' "$number" "$first" "$number" "$second"
        done <<< "$pairs"
        printf '\ndef main() -> i32:\n'
        number=0
        while IFS='|' read -r _ _ _ bootstrap; do number=$((number + 1)); printf '    return %s if size_%s("abcd") != %s\n' "$number" "$number" "$bootstrap"; done <<< "$pairs"
        echo '    0'
    } > "$work/bootstrap.elisa"
    "$ELISACORE_BIN" -emit c-archive -o "$work/bootstrap.a" "$work/bootstrap.elisa" > "$work/log" 2>&1 || fail "Stage0 refuses the pairs: $(grep -v warning: "$work/log" | head -3)"
    cc $ELISA_LINK_EXE_FLAGS "$work/bootstrap.a" -o "$work/bootstrap" -lm -lpthread
    status=0; "$work/bootstrap" || status=$?
    [ "$status" = 0 ] || fail "Stage0 now calls another function for pair $status: $(sed -n "${status}p" <<< "$pairs")"
fi

# The length of a written text counts a zero byte, and `try` asks the function that is called.
cat > "$work/length.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error Bad:
    No

def size(text: cstr) -> i32: 2

def size(text: sview) -> i32: text.len.i32()

def bytes(text: cstr) -> i32: 2

def bytes(text: view[u8]) -> i32: text.len.i32()

def read(text: cstr) -> i32: 2

def read(text: sview) -> i32 error[Bad]:
    raise Bad.No if text.len == 0
    text.len.i32()

def counted[T](value: T&, text: view[u8]) -> i32: text.len.i32()

def main() -> i32:
    flag: bool = true
    count: i32 = try read("ab\0cd") else 0
    return 1 if counted(&flag, "ab\0cd") != 5 or counted[bool](&flag, "ab" if flag else "c") != 2
    size("ab\0cd") * 100 + bytes("ab\0cd") * 10 + count - 500
EOF
for level in 0 2; do
    "$ELISAC" -emit obj "-O$level" -o "$work/length.o" "$work/length.elisa" > "$work/log" 2>&1 || fail "the lengths do not build at -O$level: $(grep -v warning: "$work/log" | head -3)"
    cc $ELISA_LINK_EXE_FLAGS "$work/length.o" "$RUNTIME" -o "$work/length" -lm -lpthread
    status=0; "$work/length" || status=$?
    [ "$status" = 55 ] || fail "the lengths of \"ab\\0cd\" at -O$level: $status instead of 55"
done

cat > "$work/plain.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error Bad:
    No

def read(text: cstr) -> i32 error[Bad]: 2

def read(text: sview) -> i32: text.len.i32()

def asked() -> i32 error[Bad]:
    try read("ab")

def main() -> i32: 0
EOF
if "$ELISAC" -emit check "$work/plain.elisa" > "$work/log" 2>&1; then fail "a \`try\` of the function that cannot fail is accepted"; fi
grep -q 'plain\.elisa:11:.*try requires a fallible expression' "$work/log" || fail "the \`try\` is refused otherwise: $(grep -v warning: "$work/log" | head -2)"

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
sed 's/^def of_a_cstr.*/def of_a_cstr(given: cstr) -> i64: 0/; s/^\( *\).*# refused$/\10/' "$work/refused.elisa" > "$work/accepted.elisa"
"$ELISAC" -emit check "$work/accepted.elisa" > "$work/log" 2>&1 || fail "the rest is refused: $(grep -v warning: "$work/log" | head -3)"

echo "texts for several functions smoke OK"
