#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A text named without a written type is a bare pointer. Stored where an `sview` belongs, it left
# the length as whatever the memory held before: `texts[0].len` gave 0, or a number of its own. The
# backend declines each of these places by its line and says what to write instead, and the same
# places take a name whose type is written.
#
# Usage: test/parity/backend_and_llvm/declines_and_verification/text_without_length_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/text-without-length.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "text without length smoke FAIL: $*" >&2; exit 1; }

cat > "$work/prelude" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"
include "std:collections.elisa"
struct KeptText:
    text: sview
EOF

# declined NAME LINE: the program on standard input, whose line LINE stores a text without its length.
declined() {
  { cat "$work/prelude"; cat; } > "$work/$1.elisa"
  local line=$(($(wc -l < "$work/prelude") + $2))
  if "$ELISAC" -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/out.txt" 2>&1; then fail "$1: accepted"; fi
  grep -q "main@$line (this is the bare pointer of a text" "$work/out.txt" ||
    fail "$1: expected line $line, got: $(grep -v 'warning:' "$work/out.txt" | head -1)"
}

declined listed 3 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    number, name = (1, "bc")
    texts: darray[sview] = [name]
    texts[0].len.i32()
EOF
declined pushed 4 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    number, name = (1, "bc")
    texts: mutable darray[sview] = []
    texts.push(name)
    texts[0].len.i32()
EOF
declined in_a_field 3 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    number, name = (1, "bc")
    held: KeptText = KeptText{text: name}
    held.text.len.i32()
EOF
declined in_a_local 3 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    number, name = (1, "bc")
    text: sview = name
    text.len.i32()
EOF
declined in_an_array 3 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    number, name = (1, "bc")
    texts: sview[2] = [name, "d"]
    texts[0].len.i32()
EOF
declined walked_in_pairs 2 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    texts: darray[sview] = [name for number, name in [(1, "a"), (2, "bc")]]
    texts[1].len.i32()
EOF
declined walked 2 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    texts: darray[sview] = [name for name in ["a", "bc"]]
    texts[1].len.i32()
EOF
declined pushed_by_its_name 4 <<'EOF'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    name = "bc"
    texts: mutable darray[sview] = []
    texts.push(name)
    texts[0].len.i32()
EOF

{ cat "$work/prelude"; cat <<'EOF'; } > "$work/typed.elisa"
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    pair: (count: i64, text: sview) = (1, "bc")
    number, name = pair
    listed: darray[sview] = [name]
    return 1 if listed[0].len != 2
    pushed: mutable darray[sview] = []
    pushed.push(name)
    return 2 if pushed[0].len != 2
    held: KeptText = KeptText{text: name}
    return 3 if held.text.len != 2
    array: sview[2] = [name, "d"]
    return 4 if array[0].len != 2 or array[1].len != 1
    pairs: darray[(count: i64, text: sview)] = [(1, "a"), (2, "bc")]
    walked: darray[sview] = [text for count, text in pairs]
    return 5 if walked[0].len != 1 or walked[1].len != 2
    own: sview = "bc"
    pushed.push(own)
    return 6 if pushed[1].len != 2
    0
EOF
for level in 0 2; do
  "$ELISAC" -O$level -emit obj -o "$work/typed.o" "$work/typed.elisa" > "$work/out.txt" 2>&1 ||
    fail "typed names at -O$level: $(grep -v 'warning:' "$work/out.txt" | head -1)"
  cc $ELISA_LINK_EXE_FLAGS "$work/typed.o" "$RUNTIME" -o "$work/typed"
  "$work/typed" || fail "typed names at -O$level exited $?"
done
echo "text without length smoke OK"
