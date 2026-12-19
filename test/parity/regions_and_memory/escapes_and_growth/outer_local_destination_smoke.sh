#!/usr/bin/env bash
# A call assigned, inside a region block, to a struct local declared before the block.
#
# The call builds its result where the local's buffers live, so only its working storage
# is in the block's region. A callee may therefore not place a buffer of its region
# parameter inside a result whose type names no region. A function may pass its region
# parameter on by name, as the standard library's region forms do.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/outer_local_destination_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/outer-local-destination.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "outer local destination smoke FAIL: $1" >&2; exit 1; }

# Builds a file at -O0 and -O2 and expects each program to exit with the given status.
runs() {
  local name="$1" expected="$2" level status
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; "$work/$name" || status=$?
    [ "$status" -eq "$expected" ] || fail "$name $level: exited $status, expected $expected"
  done
}

# The event's bytes must outlive `scratch`; the 4096 values allocated afterwards would
# overwrite them if the event had been built there.
cat > "$work/template.elisa" <<'PROGRAM'
struct Event:
    position: i64
    value: darray[u8]

struct Parsed[@r]:
    digits: darray[u8] @r

def parse[@r](text: view[u8]) -> Parsed[r] can[Abort.Panic, Memory.Allocate]:
    digits: mutable darray[u8] @r = []
    for byte in text |digits|:
        digits.push(byte)
    Parsed{digits: digits}

def event_of[@r](position: i64, text: view[u8]) -> Event can[Abort.Panic, Memory.Allocate]:
    parsed: Parsed[r] = parse[r](text)
    Event{position: position, value: RESULT}

def events_of(rows: darray[darray[u8]]&) -> darray[Event] can[Abort.Panic, Memory.Allocate]:
    for position, row in rows.enumerate() |events: mutable darray[Event] = []| -> events:
        event: mutable Event = Event{position: 0, value: []}
        region scratch(4096):
            event <- event_of[scratch](position.i64(), row[:])
        events <- events.push(event)

def main() -> i64:
    rows: darray[darray[u8]] = [[1, 2, 3], [4, 5], [6]]
    events: darray[Event] = events_of(&rows)
    churn: darray[i64] = [value for value in 0..<4096]
    total: i64 = for event in events |sum: i64 = 0| -> sum:
        sum <- sum + event.value[0].i64() + event.value.count.i64() * 10
    total + churn[0]
PROGRAM
sed 's/RESULT/[byte + 1 for byte in parsed.digits]/' "$work/template.elisa" > "$work/copied.elisa"
runs copied 74

sed 's/RESULT/parsed.digits/' "$work/template.elisa" > "$work/borrowed.elisa"
if "$ELISAC" -O0 -emit exe -o "$work/borrowed" "$work/borrowed.elisa" > "$work/log" 2>&1; then
  fail "borrowed: a region parameter's buffer inside a region-less result was accepted"
fi
grep -q 'value tied to region parameter "r" cannot be returned with a region-less type' "$work/log" ||
  fail "borrowed: wrong diagnostic: $(grep -v warning "$work/log" | head -1)"

cat > "$work/by_name.elisa" <<'PROGRAM'
include "std:collections.elisa"
include "std:utf8.elisa"
include "std:elisacore_parse_float.elisa"
include "std:elisacore_fmt_float.elisa"
include "std:elisacore_json.elisa"

def member_count[@r](text: sview) -> i64 can[Abort.Panic, Atomics{Exchange,Store}, Global{Read,Write}, Memory.Allocate, Unsafe.PointerCast]:
    document: JsonParseResult[r] = json_parse_checked[r](text) can Global{Read,Write}
    return -1 if document.code != JsonErrorCode.OK
    json_handle_object_len(json_handle_from_result(document)).i64()

def main() -> i64:
    total: mutable i64 = 0
    for _ in 0..<3 |total|:
        region scratch(4096):
            total <- total + member_count[scratch]("{\"kind\": \"refusal\", \"field\": 3}") can Global{Read,Write}
    total
PROGRAM
runs by_name 6
echo "outer local destination smoke OK: a call assigned to an outer struct local builds in that local's region; a region parameter's buffer cannot hide in a region-less result; a region parameter is passed on by name"
