#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A list of texts written out, without a type, holds `static u8&`, and none of them is a `sview`. The
# check knew that for the one name of a loop only: an element of such a list, of a local that holds
# one, and the second name of `enumerate()` reached the backend and gave invalid LLVM IR. Beside an
# element with a type, the list holds what that element is.
#
# Usage: test/parity/semantic_analysis/expression_checks/written_texts_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/written-texts.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cat > "$work/refused.elisa" <<'EOF'
def length(text: sview) -> usize:
    text.len.usize()
def in_head() -> usize:
    for text in ["one", "three"] |sum: usize = 0| -> sum:
        sum <- sum + length(text)
def enumerated() -> usize:
    for place, text in ["one", "three"].enumerate() |sum: usize = 0| -> sum:
        sum <- sum + length(text) + place
def of_local() -> usize:
    texts = ["one", "three"]
    for text in texts |sum: usize = 0| -> sum:
        sum <- sum + length(text)
def element_of_local() -> usize:
    texts = ["one", "three"]
    length(texts[1])
def element() -> usize:
    length(["one", "three"][1])
def main() -> i32:
    0
EOF
printf '%s\n' 5 8 12 15 17 > "$work/expected"
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/refused.elisa" > "$work/out.txt" 2>&1 && { echo "written texts smoke FAIL: accepted a text written out for a sview" >&2; exit 1; }
sed -nE 's/.*refused\.elisa:([0-9]+):.*argument 1 to "length" expects sview, got static u8&.*/\1/p' "$work/out.txt" | sort -n > "$work/lines"
diff "$work/expected" "$work/lines" >&2 || { echo "written texts smoke FAIL: other lines refused" >&2; exit 1; }
[ "$(grep -c 'note: write the type of the list, `darray\[sview\]`' "$work/out.txt")" -eq 5 ] || { echo "written texts smoke FAIL: the message does not name the type to write" >&2; exit 1; }

cat > "$work/taken.elisa" <<'EOF'
def length(text: sview) -> usize:
    text.len.usize()
def typed() -> usize can[Memory.Allocate, Abort.Panic]:
    texts: darray[sview] = ["one", "three"]
    for place, text in texts.enumerate() |sum: usize = 0| -> sum:
        sum <- sum + length(text) + place
def after_a_view(first: sview) -> usize can[Memory.Allocate, Abort.Panic]:
    for text in [first, "three"] |sum: usize = 0| -> sum:
        sum <- sum + length(text)
def before_a_view(last: sview) -> usize can[Memory.Allocate, Abort.Panic]:
    for text in ["one", last] |sum: usize = 0| -> sum:
        sum <- sum + length(text)
def element_before_a_view(last: sview) -> usize can[Memory.Allocate, Abort.Panic]:
    length(["one", last][0]) * 10 + length(["one", last][1])
def compared() -> usize can[Memory.Allocate, Abort.Panic]:
    for place, text in ["one", "three"].enumerate() |found: usize = 9| -> found:
        found <- place if text == "three" else found
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    return 1 if typed() != 9
    return 2 if after_a_view("one") != 8
    return 3 if before_a_view("three") != 8
    return 4 if element_before_a_view("three") != 35
    return 5 if compared() != 1
    0
EOF
if ! "$ELISAC" -emit obj -o "$work/taken.o" "$work/taken.elisa" > "$work/out.txt" 2>&1; then
  echo "written texts smoke FAIL: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)" >&2
  exit 1
fi
cc $ELISA_LINK_EXE_FLAGS "$work/taken.o" "$RUNTIME" -o "$work/taken"
"$work/taken" || { echo "written texts smoke FAIL: exited $?; the number names the function that answered wrongly" >&2; exit 1; }
echo "written texts smoke OK"
