#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A builder takes its record by value and copies bytes into it:
# `Bytes::start(1).text(bytes).extend(more)`. Each step returns a darray of bytes, which
# has no fields and carries no view of what it was handed. The holder-view store check
# used to reject views of local storage passed along such a chain, as region escapes,
# once the function had a reference parameter and some struct in the unit had a field
# named like one of the builders. A record that can hold views still keeps the view,
# and is still rejected.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
driver="$ROOT/scripts/elisac_stage1.sh"
export ELISA_STAGE1_BIN="$STAGE1"

cat >"$WORK/copy.elisa" <<'ELISA'
struct Holder:
    items: darray[u8]

# A field named like the builder below.
struct Named:
    text: sview

module Bytes:
    public:
        def start(magic: u8) -> darray[u8] can[Abort.Panic, Memory.Allocate]:
            record: mutable darray[u8] = []
            record.push(magic)
            record

        def text(record: mutable darray[u8], value: view[u8]) -> darray[u8] can[Abort.Panic, Memory.Allocate]:
            record.extend([byte for byte in value])
            record

module Records:
    using Bytes

    public:
        def built(holder: Holder&, seed: u8) -> darray[u8] can[Abort.Panic, Memory.Allocate]:
            identity: u8[32] = [seed for _ in 0..<32]
            rest: darray[u8] = [seed + 1, seed + 2]
            Bytes::start(holder.items[0]).text(identity[0:32]).extend(rest[0:rest.count])

def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    holder: Holder = Holder{items: [9]}
    named: Named = Named{text: "name"}
    record: darray[u8] = Records::built(&holder, 5)
    filler: darray[u8] = [1 for _ in 0..<4096]
    0 if record.count == 35 and record[0] == 9 and record[32] == 5 and record[34] == 7 and filler[4095] == 1 and named.text.len == 4 else 1
ELISA
bash "$driver" -emit exe -o "$WORK/copy" "$WORK/copy.elisa"
"$WORK/copy"

cat >"$WORK/retain.elisa" <<'ELISA'
struct Holder:
    items: darray[u8]

def kept(record: mutable darray[view[u8]], value: view[u8]) -> darray[view[u8]] can[Abort.Panic, Memory.Allocate]:
    record.push(value)
    record

def start() -> darray[view[u8]] can[Abort.Panic, Memory.Allocate]:
    []

def built(holder: Holder&, seed: u8) -> darray[view[u8]] can[Abort.Panic, Memory.Allocate]:
    identity: u8[32] = [seed for _ in 0..<32]
    start().kept(identity[0:32])

def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    holder: Holder = Holder{items: [9]}
    record: darray[view[u8]] = built(&holder, 5)
    0 if record.count == 1 else 1
ELISA
if bash "$driver" -emit obj -o "$WORK/retain.o" "$WORK/retain.elisa" >"$WORK/log" 2>&1; then
    echo "a record of views kept a view of a local array" >&2
    exit 1
fi
grep -q 'escapes\|outlive\|does not live long enough' "$WORK/log" || { cat "$WORK/log" >&2; exit 1; }

echo "by-value record copy smoke OK"
