#!/usr/bin/env bash
# ELISA_TARGET_LITTLE_ENDIAN and ELISA_TARGET_BIG_ENDIAN follow the architecture of the
# target triple: compile the fixture for one triple of every architecture family the
# decoder knows, and for the host, and check which of the two predicates holds. A triple
# whose architecture the linked LLVM was built without cannot be compiled for at all;
# it is skipped and listed, and the triples marked `required` must always build.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/modules_and_visibility/static_if_and_blocks/static_if_byte_order.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-static-if-byte-order.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "static_if_byte_order_smoke FAIL: $1" >&2; exit 1; }

# The value each probe returns once -O2 has folded it to `ret i64 N`.
probe_value() {
    python3 - "$1" "$2" <<'PY'
import re, sys
match = re.search(r"define [^@]*@" + sys.argv[2] + r"\(\)[^{]*\{\s*(?:\w+:\s*)?ret i64 (-?\d+)", open(sys.argv[1]).read())
print(match.group(1) if match else "none")
PY
}

# Prints "little" or "big" for one compilation, or what went wrong.
byte_order() {
    local output="$1"
    local little big
    little="$(probe_value "$output" probe_little_endian)"
    big="$(probe_value "$output" probe_big_endian)"
    case "$little$big" in
        10) echo little ;;
        01) echo big ;;
        *) echo "little=$little big=$big" ;;
    esac
}

# The host (no -target-triple): every host the compiler runs on is little-endian.
"$STAGE1" -emit llvm -O2 -o "$WORK/host.ll" "$SOURCE" >"$WORK/host.out" 2>&1 || fail "host build failed: $(cat "$WORK/host.out")"
[ "$(byte_order "$WORK/host.ll")" = little ] || fail "the host reported $(byte_order "$WORK/host.ll"), expected little"

skipped=""
while read -r triple expected requirement; do
    if ! "$STAGE1" -emit llvm -O2 -target-triple "$triple" -o "$WORK/order.ll" "$SOURCE" >"$WORK/order.out" 2>&1; then
        if [ "$requirement" != required ] && grep -q "could not resolve the requested target triple" "$WORK/order.out"; then
            skipped="$skipped $triple"
            continue
        fi
        fail "$triple did not build: $(cat "$WORK/order.out")"
    fi
    got="$(byte_order "$WORK/order.ll")"
    [ "$got" = "$expected" ] || fail "$triple reported $got, expected $expected"
done <<'TRIPLES'
x86_64-unknown-linux-gnu little required
aarch64-unknown-linux-gnu little required
aarch64-apple-darwin little required
x86_64-w64-windows-gnu little required
x86_64-unknown-freebsd little required
armv7-unknown-linux-gnueabihf little required
riscv64-unknown-linux-gnu little required
wasm32-unknown-unknown little required
aarch64_be-unknown-linux-gnu big required
armeb-unknown-linux-gnueabi big required
arm64_be-unknown-linux-gnu big
mips-unknown-linux-gnu big
mips64-unknown-linux-gnuabi64 big
mipsel-unknown-linux-gnu little
mips64el-unknown-linux-gnuabi64 little
powerpc-unknown-linux-gnu big
powerpc64-unknown-linux-gnu big
powerpc64le-unknown-linux-gnu little
ppc64le-unknown-linux-gnu little
s390x-unknown-linux-gnu big
sparc-unknown-linux-gnu big
sparcv9-sun-solaris big
sparcel-unknown-linux-gnu little
bpfeb big
bpfel little
TRIPLES
# The checker selects branches by the same predicates: a `static assert` that always
# fails reports only from the branch the target takes.
printf '%s\n' 'static if ELISA_TARGET_BIG_ENDIAN:' '    static assert 1 == 2, "big"' \
    'static if ELISA_TARGET_LITTLE_ENDIAN:' '    static assert 1 == 2, "little"' \
    'def main() -> i64:' '    0' > "$WORK/assert.elisa"
while read -r triple expected; do
    if [ "$triple" = host ]; then
        "$STAGE1" -emit llvm -o "$WORK/assert.ll" "$WORK/assert.elisa" >"$WORK/assert.out" 2>&1 || true
    else
        "$STAGE1" -emit llvm -target-triple "$triple" -o "$WORK/assert.ll" "$WORK/assert.elisa" >"$WORK/assert.out" 2>&1 || true
    fi
    got="$(grep -o 'static assert failed: [a-z]*' "$WORK/assert.out" | tr '\n' ' ' || true)"
    [ "$got" = "static assert failed: $expected " ] || fail "the checker for $triple reported '$got', expected only '$expected'"
done <<'TRIPLES'
host little
x86_64-unknown-linux-gnu little
aarch64_be-unknown-linux-gnu big
TRIPLES

# A `static error` guarded by ELISA_TARGET_BIG_ENDIAN stops only a big-endian build.
GUARD="$ROOT/test/repro/modules_and_visibility/static_if_and_blocks/static_if_byte_order_guard.elisa"
for triple in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu; do
    "$STAGE1" -emit llvm -target-triple "$triple" -o "$WORK/guard.ll" "$GUARD" >"$WORK/guard.out" 2>&1 \
        || fail "the guard stopped the little-endian $triple build: $(cat "$WORK/guard.out")"
done
if "$STAGE1" -emit llvm -target-triple aarch64_be-unknown-linux-gnu -o "$WORK/guard.ll" "$GUARD" >"$WORK/guard.out" 2>&1; then
    fail "the guard let the big-endian aarch64_be-unknown-linux-gnu build through"
fi
grep -Fq "static_if_byte_order_guard.elisa:7:13-19: static error: the wire format needs a little-endian target" "$WORK/guard.out" \
    || fail "the big-endian build did not report the guard: $(cat "$WORK/guard.out")"

[ -z "$skipped" ] || echo "static if byte order smoke: skipped (not in the linked LLVM):$skipped"
echo 'static if byte order smoke OK'
