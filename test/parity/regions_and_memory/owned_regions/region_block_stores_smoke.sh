#!/usr/bin/env bash
# What a `region` block makes is freed with the block. A value that the block stores in something
# declared outside it, by way of a call or of a reference, has to be built where that is kept. This
# holds for locals and for parameters, and in programs with and without a type that owns a region.
#
# Usage: test/parity/regions_and_memory/owned_regions/region_block_stores_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="region block stores smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

# The same prelude without the type that owns a region.
cp "$work/prelude" "$work/with_owner"
sed -e '/^struct Holder:/,/^$/d' -e '/^def opened()/,/^$/d' "$work/with_owner" > "$work/without_owner"
grep -q "owned region" "$work/without_owner" && fail "the second prelude still has an owner"

cat > "$work/shelf" <<'PROGRAM'
struct Shelf:
    numbers: mutable darray[i64]
    rows: mutable darray[Row]

def empty() -> Shelf:
    Shelf{numbers: [], rows: []}

def itself(shelf: mutable Shelf&) -> mutable Shelf&:
    shelf

def put(shelf: mutable Shelf&, values: darray[i64]) -> void:
    shelf.numbers <- values

def pair() -> (values: darray[i64], size: i64) can[Memory.Allocate, Abort.Panic]:
    (counted(100), 100)

PROGRAM

# Adds a function that runs the body from standard input with a local `shelf` and one that runs it
# with a parameter of that name. Either gives the shelf's numbers back.
checks=0
form() {
  local name="$1" body by_reference by_name
  body="$(sed 's/^/    /')"
  by_reference="$(sed 's/PLACE/\&shelf/g' <<< "$body")"
  by_name="$(sed 's/PLACE/shelf/g' <<< "$body")"
  checks=$((checks + 2))
  cat >> "$work/forms" <<PROGRAM
def local_$name() -> bool can[Memory.Allocate, Memory.Release, Abort.Panic]:
    shelf: mutable Shelf = empty()
$by_reference
    scribble() and good(&shelf.numbers)

def store_$name(shelf: mutable Shelf&) -> void can[Memory.Allocate, Memory.Release, Abort.Panic]:
$by_name

def parameter_$name() -> bool can[Memory.Allocate, Memory.Release, Abort.Panic]:
    shelf: mutable Shelf = empty()
    store_$name(&shelf)
    scribble() and good(&shelf.numbers)

PROGRAM
  printf '    return %s if not local_%s()\n    return %s if not parameter_%s()\n' "$((checks - 1))" "$name" "$checks" "$name" >> "$work/main"
}

printf 'def main() -> i32 can[Memory.Allocate, Memory.Release, Abort.Panic]:\n' > "$work/main"
: > "$work/forms"
form literal <<'BODY'
region scratch(4096):
    itself(PLACE).rows <- [Row{items: [index for index in 0..<100]}]
shelf.numbers <- shelf.rows[0].items.clone()
BODY
form comprehension <<'BODY'
region scratch(4096):
    itself(PLACE).numbers <- [index for index in 0..<100]
BODY
form block <<'BODY'
region scratch(4096):
    values =
        made = counted(100)
        made
    itself(PLACE).numbers <- values
BODY
form taken_apart <<'BODY'
region scratch(4096):
    values, size = pair()
    itself(PLACE).numbers <- values if size == 100
BODY
form handed_over <<'BODY'
region scratch(4096):
    put(itself(PLACE), counted(100))
BODY
form inner_block <<'BODY'
region scratch(4096):
    region inner(4096):
        itself(PLACE).numbers <- [index for index in 0..<100]
BODY
form grown_later <<'BODY'
region scratch(4096):
    itself(PLACE).numbers <- [index for index in 0..<99]
shelf.numbers.push(99)
BODY
printf '    0\n' >> "$work/main"
for prelude in with_owner without_owner; do
  cp "$work/$prelude" "$work/prelude"
  cat "$work/shelf" "$work/forms" "$work/main" | runs "$prelude"
done

# A name that stands for a parameter is a reference as well.
cat "$work/shelf" - <<'PROGRAM' | runs second_name
def store(shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    values =
        made = counted(100)
        made
    near = shelf
    near.numbers <- values

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    shelf: mutable Shelf = empty()
    store(&shelf)
    return 1 if not scribble()
    0 if good(&shelf.numbers) else 2
PROGRAM

echo "$SMOKE OK"
