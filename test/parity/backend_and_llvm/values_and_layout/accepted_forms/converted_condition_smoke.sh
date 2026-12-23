#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `(0.5 if step >= 100 else 0.0).f32()`: a condition whose branches are written numbers is one of them
# where it is converted, compared or multiplied, and a fraction in one branch makes it a fraction. The
# check passed it and the backend declined it. A condition of a number and a text is refused.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/accepted_forms/converted_condition_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/converted-condition.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "converted condition smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
def number(step: usize) -> f32:
    (0.5 if step >= 100 else 0.0).f32()

def with_a_whole_number(step: usize) -> f64:
    (0.5 if step >= 100 else 1).f64()

def negated(step: usize) -> f64:
    (-(0.5 if step >= 100 else 0.25)).f64()

def signed(step: usize) -> f32:
    (-0.5 if step >= 100 else 0.25).f32()

def cut(step: usize) -> i64:
    (2.9 if step >= 100 else -1.5).i64()

def nested(step: usize) -> f32:
    (0.5 if step >= 100 else (0.25 if step > 5 else 1.5)).f32()

def whole(step: usize) -> f64:
    (3 if step >= 100 else 4).f64()

def is_large(step: usize) -> bool:
    (0.5 if step >= 100 else 0.0) > 0.2

def scaled(count: i64, step: usize) -> f64:
    count * (0.5 if step >= 100 else 2.0)

# A number that has a type gives it to the condition beside it.
def narrow(value: f32, step: usize) -> f32:
    value * (0.5 if step >= 100 else 2.0)

def half(value: f32) -> f32:
    value / 2.0

def main() -> i32:
    return 1 if number(100) != 0.5 or number(99) != 0.0
    return 2 if with_a_whole_number(100) != 0.5 or with_a_whole_number(1) != 1.0
    return 3 if negated(100) != -0.5 or negated(1) != -0.25
    return 4 if signed(100) != -0.5 or signed(1) != 0.25
    return 5 if cut(100) != 2 or cut(1) != -1
    return 6 if nested(100) != 0.5 or nested(6) != 0.25 or nested(1) != 1.5
    return 7 if whole(100) != 3.0 or whole(1) != 4.0
    return 8 if not is_large(100) or is_large(1)
    return 9 if scaled(3, 100) != 1.5 or scaled(3, 1) != 6.0
    return 10 if narrow(3.0, 100) != 1.5 or narrow(3.0, 1) != 6.0
    step: usize = 100
    total: mutable f32 = 1.0
    total <- total + half((1.0 if step > 3 else 0.0).f32())
    return 11 if total != 1.5
    0
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/(0.5 if step >= 100 else 0.0).f32()/(0.5 if step >= 100 else "none").f32()/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted a condition of a number and a text"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for a condition of a number and a text"
echo "converted condition smoke OK: at O0/O2"
