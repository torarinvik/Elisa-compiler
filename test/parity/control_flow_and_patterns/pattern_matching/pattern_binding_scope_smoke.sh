#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Regression for pattern-binding scope and dominance. Match arms that reuse a binding name
# must write one shared entry-block slot; otherwise a post-match read can load an arm-local
# alloca that does not dominate the join (or silently select the wrong shadowing binding).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
PROFILE="$ROOT/test/parity/profile_hooks.c"
FIXTURE="$ROOT/test/repro/control_flow_and_patterns/matching_and_state_machines/pattern_binding_scope.elisa"
# Every arm form leaves an outer local of the binder's name alone; exits 0.
SHADOWING="$ROOT/test/repro/control_flow_and_patterns/matching_and_state_machines/match_arm_shadowing.elisa"
# What an `is` pattern left of `and` binds is read by the right operand in value position; exits 0.
AND_VALUE="$ROOT/test/repro/control_flow_and_patterns/matching_and_state_machines/pattern_and_value.elisa"
# A name that alternatives inside a payload bind is read from the variant that matched; exits 0.
ALTERNATIVES="$ROOT/test/repro/control_flow_and_patterns/matching_and_state_machines/pattern_payload_alternatives.elisa"

[[ -x "$STAGE1" ]] || { echo "pattern-binding scope smoke FAIL: no stage1 at $STAGE1" >&2; exit 1; }
[[ -f "$RUNTIME" ]] || { echo "pattern-binding scope smoke FAIL: no runtime object at $RUNTIME" >&2; exit 1; }

clang -c -O2 -o "$WORK/profile_hooks.o" "$PROFILE"

run_stage0() {
    "$STAGE0" -emit obj -O0 -o "$WORK/stage0.o" "$FIXTURE"
}

run_stage1() {
    ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/stage1.o" "$FIXTURE"
}

run_binary() {
    local tag="$1"
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$tag" "$WORK/$tag.o" "$RUNTIME" "$WORK/profile_hooks.o"
    set +e
    "$WORK/$tag"
    local actual=$?
    set -e
    [[ "$actual" -eq 63 ]] || {
        echo "pattern-binding scope smoke FAIL: $tag returned $actual, expected 63" >&2
        exit 1
    }
}

run_stage0
run_binary stage0
run_stage1
run_binary stage1

for fixture in "$SHADOWING" "$AND_VALUE" "$ALTERNATIVES"; do
    for level in -O0 -O2; do
        "$STAGE0" -emit obj "$level" -o "$WORK/fixture0.o" "$fixture"
        ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" "$level" -o "$WORK/fixture1.o" "$fixture"
        for tag in fixture0 fixture1; do
            clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$tag" "$WORK/$tag.o" "$RUNTIME" "$WORK/profile_hooks.o"
            "$WORK/$tag" > "$WORK/$tag.log" 2>&1 || {
                echo "pattern-binding scope smoke FAIL: $(basename "$fixture") from $tag at $level exited $?: $(head -1 "$WORK/$tag.log")" >&2
                exit 1
            }
        done
    done
done

echo "pattern-binding scope smoke OK: is, catch and match bindings stay in their scope, post-match loads dominate, and \`and\` sees its left pattern's bindings"
