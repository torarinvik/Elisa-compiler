#!/usr/bin/env bash
# What a function grows in a region that its parameter owns needs no region from the caller, also when
# a function it calls does the growing. Such a function can be handed over as a pointer. One that also
# grows something outside that region cannot, and the backend says so.
#
# Usage: test/parity/regions_and_memory/owned_regions/owned_growth_callback_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$REPO_ROOT/scripts/platform.sh"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
fixture="$REPO_ROOT/test/parity/fixtures/owned_growth/callback_run.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/owned-growth-callback.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "owned growth callback smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    "$ELISAC" "$level" -emit obj -o "$work/run.o" "$fixture" >"$work/log" 2>&1 || fail "$level: $(grep -v 'warning:' "$work/log" | head -4)"
    "$CLANG" $ELISA_LINK_EXE_FLAGS "$work/run.o" "$REPO_ROOT/build/runtime/elisacore_runtime.o" -o "$work/run" -lm -lpthread
    status=0
    "$work/run" || status=$?
    [[ "$status" == 0 ]] || fail "$level: the program gives $status"
done

# The same program with a function that also grows the field beside the region.
python3 - "$fixture" "$work/outside.elisa" <<'PY'
import sys

text = open(sys.argv[1], encoding="utf-8").read()
holder = "struct Kept:\n    memory: owned region\n    inner: mutable Inner @memory\n"
made = "Kept{memory: move memory, inner: empty()}"
grown = "    pushed(&kept.inner, number)\n"
assert text.count(holder) == 1 and text.count(made) == 1 and text.count(grown) == 2
text = text.replace(holder, holder + "    outside: mutable darray[i64]\n").replace(grown, grown + "    kept.outside.push(number)\n")
open(sys.argv[2], "w", encoding="utf-8").write(text.replace(made, made[:-1] + ", outside: []}"))
PY
"$ELISAC" -emit obj -o "$work/outside.o" "$work/outside.elisa" >"$work/log" 2>&1 && fail "a function that grows outside the region was handed over"
grep -Fq "callback signature does not match the expected function type" "$work/log" || fail "another refusal: $(grep -v 'warning:' "$work/log" | head -4)"
echo "owned growth callback smoke OK"
