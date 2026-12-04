#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Two modules each declare a struct named `Call`, and exported functions take
# `First::Call` and `Second::Call` by value and by reference. Each export must
# take the struct its own module declares, not the first `Call` the compiler
# saw. Links a C caller against each compiler's object and runs it.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
[ -x "$ELISACORE_BIN" ] || { echo "export_same_short_struct_names_smoke FAIL: no stage0 at $ELISACORE_BIN" >&2; exit 1; }
[ -f "$RUNTIME" ] || { echo "export_same_short_struct_names_smoke FAIL: no runtime object" >&2; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/export-same-short-struct-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
cat > "$WORK/calls.elisa" <<'ELISA'
module First:
    public:
        struct Call layout(c):
            count: u32
            scale: f32

module Second:
    public:
        struct Call layout(c):
            first: u32
            second: u32
            third: u32

def doubled_count(call: First::Call) -> u32:
    call.count * 2

def field_total(call: Second::Call) -> u32:
    call.first + call.second + call.third

def third_field(call: Second::Call&) -> u32:
    call.third

export fn first(call: First::Call) -> u32 = doubled_count
export fn second(call: Second::Call) -> u32 = field_total
export fn third(call: Second::Call&) -> u32 = third_field
ELISA
# The C caller declares the structs itself: a header would name them `First.Call`.
cat > "$WORK/caller.c" <<'C'
#include <stdint.h>
#include <stdio.h>
typedef struct { uint32_t count; float scale; } FirstCall;
typedef struct { uint32_t first; uint32_t second; uint32_t third; } SecondCall;
uint32_t first(FirstCall call);
uint32_t second(SecondCall call);
uint32_t third(const SecondCall *call);
int main(void) {
    FirstCall first_call = { 21, 0.5f };
    SecondCall second_call = { 100, 20, 3 };
    int ok = first(first_call) == 42 && second(second_call) == 123 && third(&second_call) == 3;
    printf("%s\n", ok ? "ALL OK" : "FAILED");
    return ok ? 0 : 1;
}
C
status=0
run_one() {
  local label="$1"; shift
  local level="$1"; shift
  local dir="$WORK/$label$level"; mkdir -p "$dir"
  if ! "$@" -emit obj "$level" -o "$dir/calls.o" "$WORK/calls.elisa" >"$dir/obj.log" 2>&1; then echo "export_same_short_struct_names_smoke FAIL [$label $level]: compile"; head -3 "$dir/obj.log"; status=1; return; fi
  if ! clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$dir/caller" "$WORK/caller.c" "$dir/calls.o" "$RUNTIME" >"$dir/link.log" 2>&1; then echo "export_same_short_struct_names_smoke FAIL [$label $level]: link"; head -5 "$dir/link.log"; status=1; return; fi
  out="$("$dir/caller" || true)"
  if [ "$out" != "ALL OK" ]; then echo "export_same_short_struct_names_smoke FAIL [$label $level]: C caller says: $out"; status=1; return; fi
  echo "export_same_short_struct_names_smoke OK [$label $level]: ALL OK from C"
}
for level in -O0 -O2; do
  run_one stage0 "$level" "$ELISACORE_BIN"
  run_one stage1 "$level" bash "$ROOT/scripts/elisac_stage1.sh"
done
exit $status
