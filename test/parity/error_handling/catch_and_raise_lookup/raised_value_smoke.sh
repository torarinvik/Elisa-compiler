#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `raise VALUE` for an error that is read from a value: a local, a field, an element, a call's result.
# `raise kept.fault` was read as the error `fault` of a set `kept` and refused. An error of another set
# than the function's was taken from any other value without a word, and its caller read a wrong error.
#
# Usage: test/parity/error_handling/catch_and_raise_lookup/raised_value_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/raised-value.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cat > "$work/taken.elisa" <<'EOF'
error Trouble:
    First
    Second
error Other:
    Third
struct Kept:
    fault: mutable Trouble
struct Holder:
    kept: Kept
    several: Trouble[2]
def chosen(second: bool) -> Trouble:
    Trouble.Second if second else Trouble.First
def field(kept: Kept&) -> i32 error[Trouble]:
    raise kept.fault if kept.fault == Trouble.Second
    0
def nested(holder: Holder&) -> i32 error[Trouble]:
    raise holder.kept.fault
def element(holder: Holder&, place: usize) -> i32 error[Trouble] can[Abort.Panic]:
    raise holder.several[place]
def element_of_list(faults: darray[Trouble]&) -> i32 error[Trouble] can[Abort.Panic]:
    raise faults[0]
def result() -> i32 error[Trouble]:
    raise chosen(true)
def choice(second: bool) -> i32 error[Trouble]:
    raise (Trouble.Second if second else Trouble.First)
def in_brackets(kept: Kept&) -> i32 error[Trouble]:
    raise (kept.fault)
def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    kept: Kept = Kept{fault: Trouble.Second}
    holder: Holder = Holder{kept: kept, several: [Trouble.First, Trouble.Second]}
    faults: darray[Trouble] = [Trouble.Second]
    a: i32 = catch field(&kept):
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    b: i32 = catch nested(&holder):
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    c: i32 = catch element(&holder, 1):
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    d: i32 = catch element_of_list(&faults):
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    e: i32 = catch result():
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    f: i32 = catch choice(true):
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    g: i32 = catch in_brackets(&kept):
        _: 1
        error reason: 0 if reason == Trouble.Second else 1
    a + b * 2 + c * 4 + d * 8 + e * 16 + f * 32 + g * 64
EOF
if ! "$ELISAC" -emit obj -o "$work/taken.o" "$work/taken.elisa" > "$work/out.txt" 2>&1; then
  echo "raised value smoke FAIL: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)" >&2
  exit 1
fi
cc $ELISA_LINK_EXE_FLAGS "$work/taken.o" "$RUNTIME" -o "$work/taken"
"$work/taken" || { echo "raised value smoke FAIL: exited $?; each bit is a function whose error was read wrongly" >&2; exit 1; }

cat > "$work/wrong.elisa" <<'EOF'
error Trouble:
    First
    Second
error Other:
    Third
    Fourth
error Third:
    Fifth
struct Kept:
    fault: Other
def chosen() -> Other:
    Other.Fourth
def of_local(kept: Other) -> i32 error[Trouble]:
    raise kept
def of_call() -> i32 error[Trouble]:
    raise chosen()
def of_field(kept: Kept&) -> void error[Trouble]:
    raise kept.fault
def of_element(kept: Kept[2]&) -> i32 error[Trouble]:
    raise kept[0].fault
def of_two(kept: Other) -> i32 error[Trouble, Third]:
    raise kept
def of_one_of_two(kept: Other) -> i32 error[Trouble, Other]:
    raise kept
def main() -> i32:
    0
EOF
cat > "$work/expected" <<'EOF'
wrong.elisa:14:5-10: raise expects Trouble, got Other
wrong.elisa:16:5-10: raise expects Trouble, got Other
wrong.elisa:18:5-10: raise expects Trouble, got Other
wrong.elisa:20:5-10: raise expects Trouble, got Other
wrong.elisa:22:5-10: raise expects error[Trouble, Third], got Other
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/wrong.elisa" 2>&1 | grep -v 'warning:' | sed "s|^$work/||" > "$work/actual" || true
diff -u "$work/expected" "$work/actual" >&2 || { echo "raised value smoke FAIL: other raises refused" >&2; exit 1; }
# An error of a set that nothing declares stays refused where a module's name stands before it.
cat > "$work/unknown.elisa" <<'EOF'
error Trouble:
    First
def of_unknown_set() -> i32 error[Trouble]:
    raise Faults::Unknown.First
def main() -> i32:
    0
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/unknown.elisa" > "$work/actual" 2>&1 || true
grep -qF 'raise cannot propagate tag "Unknown.First" into error[Trouble]' "$work/actual" ||
  { echo "raised value smoke FAIL: an error of an unknown set accepted" >&2; exit 1; }
echo "raised value smoke OK"
