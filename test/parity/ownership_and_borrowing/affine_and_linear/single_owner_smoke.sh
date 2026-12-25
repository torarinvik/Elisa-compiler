#!/usr/bin/env bash
# A value of an affine or linear type has one owner, whatever names it: a parameter, a local, a
# field, an element or the result of a call. It can't be cloned, and a linear result can't be
# borrowed and forgotten. A struct is judged by the module that declares it: one that only shares
# its name with a linear struct is an ordinary value. Beside these, a copy of plain numbers may
# leave the function that owns the original, and a number read out of an owner is no place that a
# call could store an address in.
#
# Usage: test/parity/ownership_and_borrowing/affine_and_linear/single_owner_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/single-owner.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "single owner smoke FAIL: $1" >&2; exit 1; }

cat > "$work/vault.inc" <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"
module Vault:
    public:
        linear struct Box:
            private:
                first: mutable u64
        affine struct Handle:
            id: i64
        struct Holder:
            box: Box
        def boxed() -> Box:
            Box{first: 3}
        def ended(box: Box) -> void:
            _ = move box
        def seen(box: Box&) -> u64:
            box.first
        def changed(box: mutable Box&) -> void:
            box.first <- box.first + 1
        def handle() -> Handle:
            Handle{id: 4}
        def id_of(handle: Handle&) -> i64:
            handle.id
        def held() -> Holder:
            Holder{box: boxed()}
        def released(holder: Holder) -> void:
            ended(move holder.box)
def main() -> i64:
    0
PROGRAM

compiled() { "$ELISAC" -O2 -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/$1.log" 2>&1; }

# taken NAME, with the program on standard input.
taken() {
  cat > "$work/$1.elisa"
  compiled "$1" || fail "$1 is refused: $(grep -v 'warning:' "$work/$1.log" | head -1)"
}

# refused NAME MESSAGE, with the program on standard input.
refused() {
  { echo 'include "./vault.inc"'; cat; } > "$work/$1.elisa"
  ! compiled "$1" || fail "$1 is taken"
  grep -qF -- "$2" "$work/$1.log" || fail "$1 lacks \"$2\": $(grep -v 'warning:' "$work/$1.log" | head -1)"
}

copied='clone cannot clone'
refused copied_local "$copied" <<'PROGRAM'
def f() -> void:
    box = Vault::boxed()
    other = clone[Vault::Box](box)
    Vault::ended(move box)
    Vault::ended(move other)
PROGRAM
refused copied_affine_local "$copied" <<'PROGRAM'
def f() -> i64:
    handle = Vault::handle()
    other = handle.clone()
    handle.id + other.id
PROGRAM
refused copied_field "$copied" <<'PROGRAM'
def f(holder: Vault::Holder&) -> void:
    b = holder.box.clone()
    Vault::ended(move b)
PROGRAM
refused copied_element "$copied" <<'PROGRAM'
def f(handles: darray[Vault::Handle]&) -> i64:
    handles[0].clone().id
PROGRAM
refused copied_result "$copied" <<'PROGRAM'
def f() -> void:
    other = Vault::boxed().clone()
    Vault::ended(move other)
PROGRAM

forgotten='linear value returned by this call must be consumed; bind it to a name'
refused forgotten_argument "$forgotten" <<'PROGRAM'
def f() -> i64:
    Vault::seen(&Vault::boxed()).i64()
PROGRAM
refused forgotten_without_ampersand "$forgotten" <<'PROGRAM'
def f() -> i64:
    Vault::seen(Vault::boxed()).i64()
PROGRAM
refused forgotten_receiver "$forgotten" <<'PROGRAM'
def f() -> i64:
    using Vault
    Vault::boxed().seen().i64()
PROGRAM

taken borrowed_affine_result <<'PROGRAM'
include "./vault.inc"
def f() -> i64:
    Vault::id_of(&Vault::handle())
PROGRAM
taken own_clone_function <<'PROGRAM'
include "./vault.inc"
def clone(handle: Vault::Handle&) -> Vault::Handle:
    Vault::Handle{id: handle.id + 1}
def f() -> i64:
    first = Vault::handle()
    second = clone(first)
    first.id + second.id
PROGRAM

# Two modules with a struct of one name, of which only the first is linear.
modules='module Held:
    public:
        linear struct Bytes:
            count: u64
        linear struct Progress:
            held: Bytes
        def lost() -> i64:
            HELD_BODY
module Other:
    public:
        struct Progress:
            count: u64
        def advanced() -> i64:
            reached: mutable Progress = Progress{count: 0}
            reached <- Progress{count: 1}
            reached.count.i64()
def main() -> i64:
    Other::advanced() - 1'
taken ordinary_namesake <<< "${modules/HELD_BODY/1}"
held_and_dropped='reached = Progress{held: Bytes{count: 1}}
            1'
printf '%s\n' "${modules/HELD_BODY/$held_and_dropped}" > "$work/linear_namesake.elisa"
! compiled linear_namesake || fail "linear_namesake is taken"
grep -qF 'linear value "reached" must be consumed before scope exit' "$work/linear_namesake.log" || fail "linear_namesake: $(head -1 "$work/linear_namesake.log")"

# An owner of a region, whose numbers may be copied out or handed on.
owner='include "std:elisacore_runtime_prelude.elisa"
struct Keeping:
    memory: owned region
    values: mutable darray[f64] @memory
    texts: mutable darray[sview] @memory
struct Copy:
    trainer: uintptr
    keeping: mutable Keeping
struct Numbers:
    values: darray[f64]
struct Texts:
    texts: darray[sview]
def made() -> Keeping can[Memory.Allocate]:
    region memory(1024)
    values: mutable darray[f64] @memory = [1.0 for _ in 0..<4]
    texts: mutable darray[sview] @memory = []
    Keeping{memory: move memory, values: move values, texts: move texts}
def main() -> i64:
    0'
{ echo "$owner"; cat <<'PROGRAM'; } | taken copied_numbers
def copied() -> Numbers can[Memory.Allocate]:
    owned: mutable Keeping = made()
    Numbers{values: owned.values.clone()}
def called(held: mutable Copy&, function: void&) -> i32 can[Unsafe.PointerCast, Unsafe.IndirectCall]:
    room: mutable f32[4] = []
    function.call_as[fn(uintptr, uintptr) -> i32](held.trainer, (&room[0]).cast[uintptr])
PROGRAM
{ echo "$owner"; cat <<'PROGRAM'; } > "$work/copied_texts.elisa"
def copied() -> Texts can[Memory.Allocate]:
    owned: mutable Keeping = made()
    Texts{texts: owned.texts.clone()}
PROGRAM
! compiled copied_texts || fail "copied_texts is taken, though its texts may lie in the freed region"

echo "single owner smoke OK"
