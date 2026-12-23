#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Reference payloads must preserve nullability, pointer values, and blob extents.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
OPT="${ELISA_OPT:-${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-enum-ref.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
compilers=("$STAGE1")
[[ ! -x "$STAGE0" ]] || compilers+=("$STAGE0")
# Borrowed payloads must survive their containing value, including when
# carried through a helper or assigned into a caller's storage.
cat > "$WORK/borrow.elisa" <<'ELISA'
struct Cell:
    value: i64

enum Record:
    Link(value: Cell&)

def borrow(cell: Cell&) -> Record:
    Record.Link(cell)
ELISA
borrow_forms=(direct alias helper implicit_helper store implicit_direct implicit_optional implicit_alias implicit_named_field implicit_projection implicit_store)
for form in "${borrow_forms[@]}"; do
    cp "$WORK/borrow.elisa" "$WORK/borrow-$form.elisa"
    case "$form" in
        direct)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def escape() -> Record:
    local = Cell{value: 42}
    Record.Link(&local)
ELISA
            ;;
        alias)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def escape() -> Record:
    local = Cell{value: 42}
    alias = Record.Link(value: &local)
    alias
ELISA
            ;;
        helper)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def escape() -> Record:
    local = Cell{value: 42}
    borrow(&local)
ELISA
            ;;
        implicit_helper)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def escape() -> Record:
    local = Cell{value: 42}
    borrow(local)
ELISA
            ;;
        store)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def store(target: mutable Record&) -> void:
    local = Cell{value: 42}
    target <- Record.Link(&local)
ELISA
            ;;
        implicit_direct)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def escape() -> Record:
    local = Cell{value: 42}
    Record.Link(local)
ELISA
            ;;
        implicit_optional)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
enum MaybeRecord:
    Link(value: Cell&?)

def escape() -> MaybeRecord:
    local = Cell{value: 42}
    MaybeRecord.Link(local)
ELISA
            ;;
        implicit_alias)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
module Payloads:
    public:
        type Link = Cell&?

enum MaybeRecord:
    Link(value: Payloads::Link)

def escape() -> MaybeRecord:
    local = Cell{value: 42}
    MaybeRecord.Link(local)
ELISA
            ;;
        implicit_named_field)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
struct Holder:
    cell: Cell

module Registry:
    public:
        enum Entry:
            Link(marker: i64, value: Cell&)

def escape() -> Registry::Entry:
    local = Holder{cell: Cell{value: 42}}
    Registry::Entry.Link(value: local.cell, marker: 12)
ELISA
            ;;
        implicit_projection)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
struct Holder:
    cell: Cell

struct Lens:
    holder: Holder&

def escape() -> Record:
    local = Holder{cell: Cell{value: 42}}
    lens = Lens{holder: &local}
    Record.Link(lens.holder.cell)
ELISA
            ;;
        implicit_store)
            cat >> "$WORK/borrow-$form.elisa" <<'ELISA'
def store(target: mutable Record&) -> void:
    local = Cell{value: 42}
    target <- Record.Link(local)
ELISA
            ;;
    esac
done
cat > "$WORK/copied-payload.elisa" <<'ELISA'
module Labels:
    public:
        const enum Mark of u8:
            First

type Mark = Labels::Mark

enum Entry:
    Text(value: sview)
    Entries(values: darray[sview], mark: Mark)

module Copy:
    private:
        def first(values: darray[sview]&) -> Entry:
            Entry.Text(values[0])

    public:
        def choose(value: Entry) -> Entry:
            match value:
                Entry.Entries(entries, _):
                    first(entries)
                _:
                    value

        def make() -> Entry can[Memory.Allocate, Abort.Panic]:
            values: darray[sview] = ["caller"]
            first(&values)

def length(value: Entry) -> i32:
    match value:
        Entry.Text(text):
            text.len.i32()
        _:
            0

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    values: darray[sview] = ["outside"]
    made = Copy::make() can[Memory.Allocate, Abort.Panic]
    0 if length(made) == 6 and length(Copy::choose(Entry.Entries(values, Labels::Mark.First))) == 7 else 1
ELISA
cp "$WORK/borrow.elisa" "$WORK/implicit-live.elisa"
cp "$WORK/borrow.elisa" "$WORK/temporary-payload.elisa"
cat >> "$WORK/temporary-payload.elisa" <<'ELISA'
def invalid() -> Record:
    Record.Link(Cell{value: 42})
ELISA
cat >> "$WORK/implicit-live.elisa" <<'ELISA'
struct Holder:
    cell: Cell

struct Lens:
    holder: Holder&

def forward(cell: Cell&) -> Record:
    same = cell
    Record.Link(same)

def field(input: Holder&) -> Record:
    Record.Link(input.cell)

def through_field(input: Holder&) -> Record:
    lens: Lens = Lens{holder: input}
    Record.Link(lens.holder.cell)

def read(record: Record) -> i64:
    match record:
        Record.Link(cell):
            cell.value

def main() -> i32:
    cell = Cell{value: 42}
    owner = Holder{cell: Cell{value: 19}}
    0 if read(Record.Link(cell)) == 42 and read(forward(&cell)) == 42 and read(field(&owner)) == 19 and read(through_field(&owner)) == 19 else 1
ELISA
cat > "$WORK/borrowed-contents.elisa" <<'ELISA'
struct Cell:
    number: i32

enum Entry:
    Linked(cell: Cell&)

def pick(cells: darray[Cell&]&) -> Entry:
    Entry.Linked(cells[0])

def forward(cells: darray[Cell&]&) -> Entry:
    pick(cells)

def escape() -> Entry can[Memory.Allocate, Abort.Panic]:
    local = Cell{number: 4}
    cells: darray[Cell&] = [&local]
    forward(&cells)
ELISA
cat > "$WORK/inline-view.elisa" <<'ELISA'
enum Entry:
    Bytes(value: view[u8])

def borrow(bytes: u8[2]&) -> Entry:
    Entry.Bytes(bytes[:])

def escape() -> Entry:
    bytes: u8[2] = [1, 2]
    borrow(bytes)
ELISA
for compiler in "${compilers[@]}"; do
    for level in 0 2; do
        for fixture in copied-payload implicit-live; do
            "$compiler" -emit obj "-O$level" -o "$WORK/$fixture.o" "$WORK/$fixture.elisa"
            "${ELISA_CLANG:-clang}" $ELISA_LINK_EXE_FLAGS -fno-builtin -o "$WORK/$fixture" "$WORK/$fixture.o" "$RUNTIME" "$ROOT/scripts/pymodule_runtime_fallback.c" "$ROOT/test/parity/profile_hooks.c"
            "$WORK/$fixture"
        done
        for repro in zeroed_enum_nullable_payload enum_reference_payload_roundtrip; do
            "$compiler" -emit obj "-O$level" -o "$WORK/valid.o" "$ROOT/test/repro/zeroed_initialization/enum_representation/$repro.elisa"
            "${ELISA_CLANG:-clang}" $ELISA_LINK_EXE_FLAGS -fno-builtin -o "$WORK/valid" "$WORK/valid.o" "$RUNTIME" "$ROOT/scripts/pymodule_runtime_fallback.c" "$ROOT/test/parity/profile_hooks.c"
            set +e
            "$WORK/valid"
            status=$?
            set -e
            [[ "$status" == 42 ]] || { echo "$repro returned $status at O$level" >&2; exit 1; }
            "$compiler" -emit llvm "-O$level" -o "$WORK/valid.ll" "$ROOT/test/repro/zeroed_initialization/enum_representation/$repro.elisa"
            "$OPT" -passes=verify -disable-output "$WORK/valid.ll"
        done
        output="$WORK/invalid.ll"
        if "$compiler" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/enum_representation/zeroed_enum_active_reference.elisa" > "$WORK/invalid.log" 2>&1; then
            echo 'accepted zeroed active non-null reference payload' >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || { echo 'invalid reference payload left LLVM output' >&2; exit 1; }
        rg -q 'zeroed' "$WORK/invalid.log" || { cat "$WORK/invalid.log" >&2; exit 1; }
        if "$compiler" -emit obj "-O$level" -o "$WORK/temporary.o" "$WORK/temporary-payload.elisa" > "$WORK/temporary.log" 2>&1; then
            echo "$compiler accepted a temporary value in a reference payload at O$level" >&2
            exit 1
        fi
        [[ ! -e "$WORK/temporary.o" ]] || failed_here
        rg -q 'enum constructor argument.*expects' "$WORK/temporary.log" || { cat "$WORK/temporary.log" >&2; exit 1; }
        for form in "${borrow_forms[@]}"; do
            if "$compiler" -emit obj "-O$level" -o "$WORK/escape.o" "$WORK/borrow-$form.elisa" > "$WORK/escape.log" 2>&1; then
                echo "$compiler accepted a $form enum payload borrowing function-local storage" >&2
                exit 1
            fi
            [[ ! -e "$WORK/escape.o" ]] || failed_here
            rg -q 'function-local storage' "$WORK/escape.log" || { cat "$WORK/escape.log" >&2; exit 1; }
        done
        for fixture in borrowed-contents inline-view; do
            if "$compiler" -emit obj "-O$level" -o "$WORK/escape.o" "$WORK/$fixture.elisa" > "$WORK/escape.log" 2>&1; then
                echo "$compiler accepted an escaping borrow in $fixture at O$level" >&2
                exit 1
            fi
            [[ ! -e "$WORK/escape.o" ]] || failed_here
            rg -q 'function-local storage|region dependency facts include an inferred local region' "$WORK/escape.log" || { cat "$WORK/escape.log" >&2; exit 1; }
        done
    done
    for level in 0 2; do
        "$compiler" -emit llvm "-O$level" -target-triple wasm32-unknown-wasi -o "$WORK/wasm.ll" "$ROOT/test/repro/zeroed_initialization/enum_representation/enum_reference_payload_roundtrip.elisa"
        "$OPT" -passes=verify -disable-output "$WORK/wasm.ll"
        "${ELISA_WASM_CLANG:-$ELISA_LLVM_BIN_DIR/clang}" --target=wasm32-unknown-wasi -c "$WORK/wasm.ll" -o "$WORK/wasm.o"
        rg -q 'target datalayout = .*p:32:32' "$WORK/wasm.ll"
    done
done
"$STAGE1" -emit llvm -O0 -o "$WORK/layout.ll" "$ROOT/test/repro/zeroed_initialization/enum_representation/enum_reference_payload_roundtrip.elisa"
rg -q '^define (internal )?i64 @nullable_score\(\{ i32, \[1 x i64\] \}' "$WORK/layout.ll"
rg -q '^define (internal )?i64 @direct_score\(\{ i32, \[1 x i64\] \}' "$WORK/layout.ll"
rg -q '^define (internal )?i64 @pair_score\(\{ i32, \[2 x i64\] \}' "$WORK/layout.ll"
echo 'enum reference payload smoke OK: null/direct/multi-field/alias/nested roundtrips at O0/O2; wasm32 LLVM verification and object emission'
