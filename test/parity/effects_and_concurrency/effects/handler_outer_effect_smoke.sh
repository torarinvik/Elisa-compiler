#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A handler whose clause performs the effect of a handler further out, `number(...) can[Asked]`. The
# effect it handles and the helpers that perform that one do not name `Asked`. A function that
# installs the handler may leave `Asked` to its caller by naming it in its row, also through several
# functions, for several callers with handlers of their own, and in a library that nobody calls.
# The programs in test/fixtures/effects/handler_forwarding cover the effect that the clause itself
# handles: through several levels, in loops, across modules, for a generic handler, with an operation
# that raises, with captures that change or grow, and with two effects that ask for each other.
# Those in test/fixtures/effects/unused_helpers have a function that answers one effect, leaves the
# others to its caller, and that nothing calls.
#
# Usage: test/parity/effects_and_concurrency/effects/handler_outer_effect_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/handler-outer-effect.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

cat > "$work/memories.elisa" <<'EOF'
module Memories:
    public:
        effect Known:
            def number(place: usize) -> i32

        def searched() -> i32 can[Known]:
            Known.number(1) + Known.number(1)

        effect Asked:
            def number(place: usize) -> i32

        handler static Remembering(kept: mutable i32&) for Known:
            def number(place: usize) -> i32 can[Asked]:
                kept <- Asked.number(place) if kept == 0 else kept
                kept

        handler static Plain(value: i32) for Known:
            def number(place: usize) -> i32:
                value

        handler static Doubling(factor: i32) for Asked:
            def number(place: usize) -> i32:
                factor * place.i32()

        def whole() -> i32 can[Asked]:
            kept: mutable i32 = 0
            can Known with Remembering(&kept):
                searched()

        def further() -> i32 can[Asked]:
            whole() + Asked.number(0)

        # The clause performs the outer effect through a function that declares it.
        def helped(place: usize) -> i32 can[Asked]:
            Asked.number(place)

        handler static Helping(unused: i32) for Known:
            def number(place: usize) -> i32 can[Asked]:
                helped(place)

        def helped_whole() -> i32 can[Asked]:
            can Known with Helping(0):
                searched()

        def through_a_function(factor: i32) -> i32:
            can Asked with Doubling(factor):
                return helped_whole()

        def plain() -> i32:
            can Known with Plain(20):
                searched()
EOF
program() { { echo 'include "memories.elisa"'; cat; } > "$work/$1.elisa"; }
program left_to_caller <<'EOF'
def whole_with(factor: i32) -> i32:
    can Memories::Asked with Memories::Doubling(factor):
        return Memories::whole()
def further_with(factor: i32) -> i32:
    can Memories::Asked with Memories::Doubling(factor):
        return Memories::further()
def main() -> i32:
    return 1 if whole_with(3) != 6
    return 2 if further_with(5) != 10
    return 4 if Memories::through_a_function(7) != 14
    return 3 if Memories::plain() != 40
    0
EOF
program installed_together <<'EOF'
def main() -> i32:
    kept: mutable i32 = 0
    can Memories::Asked with Memories::Doubling(3):
        can Memories::Known with Memories::Remembering(&kept):
            return Memories::searched() - 6
EOF
program nobody_calls <<'EOF'
def main() -> i32:
    Memories::plain() - 40
EOF
for name in left_to_caller installed_together nobody_calls; do
  for level in -O0 -O2; do
    if ! "$ELISAC" $level -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/out.txt" 2>&1; then
      fail "$name $level: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    elif ! cc $ELISA_LINK_EXE_FLAGS "$work/$name.o" "$RUNTIME" -o "$work/$name" 2> "$work/link.txt"; then
      fail "$name $level: does not link"
    else
      "$work/$name" || fail "$name $level: exited $?"
    fi
  done
done

expect_rejection() {
  "$ELISAC" -emit check "$work/$1.elisa" > "$work/out.txt" 2>&1 && fail "$1: accepted"
  grep -qF -- "$2" "$work/out.txt" || fail "$1: other words: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
}
program no_outer_handler <<'EOF'
def main() -> i32:
    kept: mutable i32 = 0
    can Memories::Known with Memories::Remembering(&kept):
        return Memories::searched()
EOF
expect_rejection no_outer_handler 'the clause "number" of an installed handler performs abstract effect "Asked", which requires an installed handler around it'
sed 's/i32 can\[Asked\]:$/i32:/' "$work/memories.elisa" > "$work/undeclared.elisa"
printf 'def main() -> i32:\n    0\n' >> "$work/undeclared.elisa"
expect_rejection undeclared 'abstract effect operation Asked.number requires an installed handler; if an outer handler serves it, write can[Asked] on this clause'

for source in "$REPO_ROOT"/test/fixtures/effects/{handler_forwarding,unused_helpers}/*.elisa; do
  name="$(basename "$source" .elisa)"
  case "$name" in *.neg) continue ;; esac
  for level in -O0 -O2; do
    if ! "$ELISAC" $level -emit exe -o "$work/$name" "$source" > "$work/out.txt" 2>&1; then
      fail "$name $level: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    else
      "$work/$name" || fail "$name $level: exited $?"
    fi
  done
done
cp "$REPO_ROOT"/test/fixtures/effects/{handler_forwarding,unused_helpers}/*.neg.elisa "$work"
expect_rejection no_outer_handler.neg 'the clause "value" of an installed handler performs abstract effect "Ask", which requires an installed handler around it'
expect_rejection recursive_installation.neg 'effectful helper "down" requires an installed handler for abstract effect "Ask"'
expect_rejection permission_without_installer.neg 'requires can[Global] and has no explicit local effect grant'
# The refusal of a call names the effects that lack a handler, and no others.
expect_missing() {
  local effect
  for effect in $3; do expect_rejection "$1" "effectful helper \"$2\" requires an installed handler for abstract effect \"$effect\""; done
  for effect in First Second Third; do
    case " $3 " in *" $effect "*) continue ;; esac
    if grep -qF "abstract effect \"$effect\"" "$work/out.txt"; then fail "$1: names $effect, which has a handler"; fi
  done
}
expect_missing missing_on_a_call.neg answers_first "Second Third"
expect_missing without_a_row.neg asks "Second Third"
expect_missing partial_row.neg asks "Third"
expect_missing partial_row_beside_another.neg asks "Third"
expect_missing served_around_the_call.neg asks "Second Third"

[ "$failures" -eq 0 ] || { echo "handler outer effect smoke: $failures failure(s)" >&2; exit 1; }
echo "handler outer effect smoke OK"
