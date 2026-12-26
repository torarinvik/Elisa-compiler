#!/usr/bin/env bash
# HANDLER-CAPTURE ESCAPE: a local owner's storage reaches a parameter through a filled container.
#
#   buf: darray[u8] = ...; captures: mutable darray[Prm] = []
#   rebind ok, parser = parser.parse_named(captures, buf.as_sview())   # fills captures from buf
#   for capture in captures: parser.params <- parser.params.push(capture)  # escapes buf
#
# stage0 (recordCallFilledElementStates / fillMayAdopt) rejects this with a RegionStoreEscape
# into "__rg_<param>"; stage1 accepted it and the parameter outlived the frame's buffer.
# stage1 now mirrors the rule in src/semantic/regions/views/check_handler_capture_escape.elisa.
#
#   1. every test/repro/borrow_and_escape_suites/handler_capture_escape/rejected/*.elisa (and the older
#      handler_capture_local_escape.neg.elisa) is rejected by BOTH compilers with no object
#      written, and stage1's error lines (path stripped) equal stage0's, less its repetitions;
#   2. every accepted/*.elisa (and handler_capture_local_escape.pos.elisa) is accepted by both
#      and both write a non-empty object, except indexed_element_push_adopted.elisa.
#
# A callee that may adopt (a void grower) still taints the filled container from a local
# owner argument, as stage0 merges every argument's element state (pr2/void2).
# A handler that itself adopts (its only writable reference is the struct it stores into)
# builds its locals in that parameter's region, so nothing stored there dangles
# (src/semantic/regions/views/check_handler_capture_adoption.elisa).
# That is where Stage0 places them. Stage1 does not yet: the text that
# indexed_element_push_adopted.elisa leaves in `parser` would be freed with the function. The
# program is right, and Stage1 refuses it only for as long as it does not place the locals as
# Stage0 does. Once it does, the check of this fixture fails, and the fixture belongs with the
# others again.
# Known, deliberately not covered: hc1p (stage0 lmut-alias rule).
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
DIR="$ROOT/test/repro/borrow_and_escape_suites/handler_capture_escape"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"

python3 "$ROOT/test/proofs/semantic_regions/escape_stack_and_identity/check_handler_capture_escape_owner_identity.py"

source "$ROOT/test/parity/shared/resolve_elisac.sh"
stage0="$ELISACORE_BIN"
[[ -x "$stage0" ]] || { echo "handler-capture-escape FAIL: missing stage0 at $stage0" >&2; exit 2; }
stage1=(bash "$ROOT/scripts/elisac_stage1.sh")

# stage0 writes a ZERO-BYTE object for a source under /private/tmp; keep outputs under /tmp.
work="$(mktemp -d /tmp/handler_capture_escape.XXXXXX)"
trap 'rm -rf "$work"' EXIT INT TERM HUP
failed=0
count=0
fail() { echo "  FAIL $1"; failed=$((failed + 1)); }

. "$ROOT/test/parity/regions_and_memory/escapes_and_growth/region_store_messages.sh"

check_rejected() {
    local fixture="$1" name; name="$(basename "$fixture")"
    count=$((count + 1))
    rm -f "$work/s0.o" "$work/s1.o"
    "$stage0" -emit obj -o "$work/s0.o" "$fixture" > "$work/s0.log" 2>&1; local r0=$?
    "${stage1[@]}" -emit obj -o "$work/s1.o" "$fixture" > "$work/s1.log" 2>&1; local r1=$?
    [[ $r0 -ne 0 && ! -s "$work/s0.o" ]] || { fail "$name: stage0 accepted (rc=$r0)"; return; }
    [[ $r1 -ne 0 && ! -s "$work/s1.o" ]] || { fail "$name: stage1 accepted (rc=$r1)"; return; }
    if ! diff <(stage0_errors_of "$work/s0.log") <(errors_of "$work/s1.log") > "$work/diff"; then
        fail "$name: diagnostics differ (< stage0, > stage1)"; sed 's/^/      /' "$work/diff"
    fi
}

check_accepted() {
    local fixture="$1" name; name="$(basename "$fixture")"
    count=$((count + 1))
    rm -f "$work/s0.o" "$work/s1.o"
    "$stage0" -emit obj -o "$work/s0.o" "$fixture" > "$work/s0.log" 2>&1; local r0=$?
    "${stage1[@]}" -emit obj -o "$work/s1.o" "$fixture" > "$work/s1.log" 2>&1; local r1=$?
    [[ $r0 -eq 0 && -s "$work/s0.o" ]] || { fail "$name: stage0 rejected (rc=$r0)"; errors_of "$work/s0.log" | head -3; }
    [[ $r1 -eq 0 && -s "$work/s1.o" ]] || { fail "$name: stage1 rejected (rc=$r1)"; errors_of "$work/s1.log" | head -3; }
}

# Stage0 accepts the program; Stage1 refuses the store at the line and columns PLACE.
check_not_placed_yet() {
    local fixture="$1" place="$2" name; name="$(basename "$fixture")"
    count=$((count + 1))
    rm -f "$work/s0.o" "$work/s1.o"
    "$stage0" -emit obj -o "$work/s0.o" "$fixture" > "$work/s0.log" 2>&1; local r0=$?
    "${stage1[@]}" -emit obj -o "$work/s1.o" "$fixture" > "$work/s1.log" 2>&1; local r1=$?
    [[ $r0 -eq 0 && -s "$work/s0.o" ]] || { fail "$name: stage0 rejected (rc=$r0)"; errors_of "$work/s0.log" | head -3; }
    if [[ $r1 -eq 0 ]]; then
        fail "$name: stage1 accepts it; if it places the locals in the parameter's region now, check it with the other accepted fixtures"
    elif [[ -s "$work/s1.o" ]] || ! grep -q "$name:$place: value escapes its inferred region" "$work/s1.log"; then
        fail "$name: stage1 rejected it for another reason (rc=$r1)"; errors_of "$work/s1.log" | head -3
    fi
}

for fixture in "$DIR"/rejected/*.elisa "$ROOT/test/repro/ownership_and_borrowing/references_and_optionals/handler_capture_local_escape.neg.elisa"; do
    check_rejected "$fixture"
done
for fixture in "$DIR"/accepted/*.elisa "$ROOT/test/repro/ownership_and_borrowing/references_and_optionals/handler_capture_local_escape.pos.elisa"; do
    [[ "$fixture" == */indexed_element_push_adopted.elisa ]] || check_accepted "$fixture"
done
check_not_placed_yet "$DIR/accepted/indexed_element_push_adopted.elisa" 25:36-37

if [[ $failed -ne 0 ]]; then
    echo "handler-capture-escape: $failed of $count FAILED"
    exit 1
fi
echo "handler-capture-escape OK ($((count - 1)) fixtures agree with stage0; stage1 refuses 1, whose locals it does not place yet)"
