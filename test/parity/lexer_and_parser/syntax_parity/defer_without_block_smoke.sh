#!/usr/bin/env bash
# A bare `defer EXPRESSION` is refused with a diagnostic naming `defer block:` and
# `defer function:`; it used to be accepted and its expression silently dropped.
# The two block forms still run their code.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/defer_without_block.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-defer-without-block.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "defer_without_block_smoke FAIL: $1" >&2; exit 1; }

if "$STAGE1" -emit llvm -o "$WORK/bare.ll" "$SOURCE" >"$WORK/bare.out" 2>&1; then
    fail "the bare defer was accepted"
fi
grep -Fq 'defer_without_block.elisa:9:5-10: `defer` needs a block to run: write `defer block:`' "$WORK/bare.out" \
    || fail "missing the defer diagnostic in: $(cat "$WORK/bare.out")"

cat > "$WORK/forms.elisa" <<'ELISA'
def released(counter: mutable view[u64]) -> void:
    counter[0] <- counter[0] + 1

def at_return(counter: mutable view[u64]) -> u64:
    defer function:
        released(counter)
    counter[0]

def at_block_end(counter: mutable view[u64], entered: bool) -> u64:
    if entered:
        defer block:
            released(counter)
        counter[0] <- counter[0] + 10
    counter[0]

def main() -> i64:
    counter: mutable darray[u64] = [0]
    return 1 if at_return(counter[0:1]) != 0 or counter[0] != 1
    return 2 if at_block_end(counter[0:1], true) != 12 or counter[0] != 12
    0
ELISA
"$STAGE1" -emit exe -o "$WORK/forms" "$WORK/forms.elisa" >"$WORK/forms.out" 2>&1 || fail "the block forms did not build: $(cat "$WORK/forms.out")"
"$WORK/forms" || fail "check $? of the block forms did not hold"
echo 'defer without block smoke OK'
