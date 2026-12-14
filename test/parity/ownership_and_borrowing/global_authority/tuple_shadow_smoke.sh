#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-tuple-shadow.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

cat > "$WORK/local.elisa" <<'EOF'
global mutable counter: i64 = 0

def save(current: i64&) -> i64 can[Global.Write]:
    can Global.Write:
        counter <- 9
    current

def main() -> i64 can[Global.Write]:
    counter, other = (7, 2)
    (save(&counter) can Global.Write) - 7
EOF
cat > "$WORK/loop.elisa" <<'EOF'
global mutable counter: i64 = 0

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    rows: darray[i64] = [7]
    counter, other =
        while counter < 1 |counter: mutable i64 = 0, other: mutable darray[bool] = [false for _ in rows]| -> (counter, other):
            other[counter] <-
                x: bool = true
                x
            counter += 1
    counter - 1 if other[0] else 2
EOF
cat > "$WORK/scope.elisa" <<'EOF'
global mutable counter: i64 = 0
struct Pair:
    value: i64

module Test:
    public:
        def run() -> i64:
            counter, other =
                pair: Pair = Pair{value: 7}
                (pair, 7)
            counter.value - other

def main() -> i64:
    Test::run()
EOF
for name in local loop scope; do
    "$STAGE1" -emit exe -o "$WORK/$name" "$WORK/$name.elisa"
    "$WORK/$name"
done

sed 's/(7, 2)/(7, counter)/' "$WORK/local.elisa" > "$WORK/initializer.elisa"
sed '/^def main/,$d' "$WORK/local.elisa" > "$WORK/after.elisa"
cat >> "$WORK/after.elisa" <<'EOF'
def main() -> i64 can[Global.Read, Global.Write]:
    result =
        counter, other = (7, 2)
        save(&counter) can Global.Write
    can Global{Read,Write}:
        result + (save(&counter) can Global.Write)
EOF
for name in initializer after; do
    if "$STAGE1" -emit exe -o "$WORK/$name" "$WORK/$name.elisa" >"$WORK/$name.log" 2>&1; then
        echo "unexpectedly accepted $name" >&2
        exit 1
    fi
done
grep -F 'mutable global read requires' "$WORK/initializer.log"
grep -F 'writes global "counter" while the caller lends it' "$WORK/after.log"

# Only the untyped target reuses a binding. The typed result still declares a local.
cat > "$WORK/threaded.elisa" <<'EOF'
def advance(state: lmut i64) -> i64:
    state <- state + 1
    state

def next_value(state: lmut i64) -> i64:
    rebind value: i64, state = advance(state)
    value
EOF
"$STAGE1" -emit obj -o "$WORK/threaded.o" "$WORK/threaded.elisa"
sed '/^    rebind/i\
    value: i64 = 0
' "$WORK/threaded.elisa" > "$WORK/duplicate.elisa"
if "$STAGE1" -emit obj -o "$WORK/duplicate.o" "$WORK/duplicate.elisa" >"$WORK/duplicate.log" 2>&1; then
    echo 'unexpectedly accepted duplicate result binding' >&2
    exit 1
fi
grep -F 'duplicate local "value"' "$WORK/duplicate.log"
