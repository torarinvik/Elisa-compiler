#!/usr/bin/env bash
# Storing plain values beside a struct that holds views.
#
# A number computed from a field, or a chain of calls that resizes an owned array, borrows
# nothing, so it may be stored anywhere. A struct is recognised by its name, which a type
# parameter may share: that hides the struct only where the parameter is declared.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/plain_value_store_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/plain-value.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "plain value store smoke FAIL: $1" >&2; exit 1; }

# Builds standard input at -O0 and -O2 and expects each program to exit with 4.
runs() {
  local name="$1" level status
  cat > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; "$work/$name" || status=$?
    [ "$status" -eq 4 ] || fail "$name $level: exited $status, expected 4"
  done
}
runs resized_in_chain <<'PROGRAM'
struct Span:
    first: i64
    limit: i64

struct Keeper:
    mutable part: view[u8]

def spans() -> darray[Span] can[Memory.Allocate]:
    [Span{first: 1, limit: 3}]

def resized(source: view[u8], size: usize, held: mutable Keeper&) -> i64 can[Memory.Allocate, Abort.Panic]:
    held.part <- source
    arena, root =
        while arena.count > size |arena: mutable darray[u8] = [byte for byte in source], answer: mutable darray[u8] = [0 for _ in 0..<source.len]| -> (arena, spans()[0]):
            rebind arena, start: usize =
                begin: usize = size - 1
                (arena, begin)
            arena <- arena.truncate(start).extend(answer[0:1])
    root.limit - root.first + arena.count.i64()

def main() -> i64:
    source: u8[4] = [1, 2, 3, 4]
    held: mutable Keeper = Keeper{part: source[0:0]}
    can Memory.Allocate, Abort.Panic:
        resized(source[0:4], 2, &held)
PROGRAM
runs struct_named_as_parameter <<'PROGRAM'
struct Span:
    limit: i64

struct Keeper:
    mutable part: view[u8]

struct Scratch:
    spans: mutable darray[Span]

struct Reply:
    length: i64

struct Cell[Reply]:
    value: Reply

def held[Reply](cell: Cell[Reply]) -> Reply:
    cell.value

def invoked(source: view[u8]) -> Reply:
    Reply{length: source.len.i64()}

def answered(source: view[u8], keeper: mutable Keeper&) -> i64 can[Memory.Allocate, Abort.Panic]:
    keeper.part <- source
    local: darray[u8] = [byte for byte in source]
    scratch: mutable Scratch = Scratch{spans: []}
    reply: Reply = invoked(local[0:3])
    scratch.spans.push(Span{limit: reply.length})
    scratch.spans[0].limit + held(Cell[i64]{value: 1})

def main() -> i64:
    source: u8[4] = [1, 2, 3, 4]
    keeper: mutable Keeper = Keeper{part: source[0:0]}
    can Memory.Allocate, Abort.Panic:
        answered(source[0:4], &keeper)
PROGRAM
echo "plain value store smoke OK: 2 programs stored plain values at -O0 and -O2"
