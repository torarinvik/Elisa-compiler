#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Resumable handlers: a clause that takes `Effects::Resume[Reply, Answer]` receives the rest
# of the installed computation as a one-shot continuation. Each positive program suspends a
# recursive helper and must exit 0 at -O0, with and without debug information, and at -O2 (it subtracts its expected answer). Each
# negative program must be refused with its one diagnostic. Cancellation runs the
# destructors and releases the regions of every abandoned frame, at each suspension point of
# a program in turn and at random points of 2,000 random walks.
#
# Usage: test/parity/effects_and_concurrency/effects/resumable_effect_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/effects/resumable"
RUNTIME="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}"
work="$(mktemp -d "${TMPDIR:-/tmp}/resumable-effect.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for program in resumable_helper_with_own_handler resumable_deep_recursion resumable_cancel resumable_cancel_every_point resumable_cancel_random resumable_mixed_clauses resumable_global_grants resumable_generator resumable_generator_early_stop resumable_cancel_drops resumable_kept_in_tuple resumable_kept_in_optional resumable_kept_in_aggregates resumable_owned_protocol resumable_owned_protocol_collection resumable_dynamic_protocol resumable_hidden_protocol resumable_mixed_protocol_callbacks resumable_generic_protocol_callback resumable_hidden_protocol_errors resumable_protocol_collection resumable_cancel_drops_in_loop resumable_region_answer resumable_no_reply resumable_generators_library resumable_module_large_values resumable_borrowed_capture_scoped resumable_fallible_production resumable_parked_answers resumable_scheduling_routines resumable_scheduling_pipe resumable_parking_tickets resumable_owned_values resumable_kept_arguments resumable_borrowed_reply resumable_read_in_place resumable_packed_store resumable_own_names resumable_null_answer resumable_handler_declared_later; do
  for level in -O0 -O2 "-O0 -g"; do
    # shellcheck disable=SC2086 # a level is one or two arguments
    if ! "$ELISAC" $level -emit obj -o "$work/$program.o" "$FIXTURES/$program.elisa" > "$work/out.txt" 2>&1; then
      fail "$program $level: rejected: $(head -1 "$work/out.txt")"
    elif ! cc $ELISA_LINK_EXE_FLAGS "$work/$program.o" "$RUNTIME" -o "$work/$program" 2> "$work/link.txt"; then
      fail "$program $level: does not link: $(head -1 "$work/link.txt")"
    else
      status=0
      "$work/$program" || status=$?
      [ "$status" -eq 0 ] || fail "$program $level: exited $status"
    fi
  done
done

# The interpreter mode builds its own module, so it must lower handlers as well.
ELISA_RUNTIME_OBJ="$RUNTIME" "$ELISAC" -emit interpret "$FIXTURES/resumable_generator.elisa" > "$work/out.txt" 2>&1 &&
  grep -Eq '^\[ result +\] 0$' "$work/out.txt" ||
  fail "resumable_generator interpreted: $(grep -v 'warning:' "$work/out.txt" | head -1)"

# Peak resident memory of a run, in bytes.
peak_bytes() {
  if [ "$(uname)" = Darwin ]; then
    /usr/bin/time -l "$1" 2>&1 >/dev/null | awk '/maximum resident set size/ {print $1}'
  else
    /usr/bin/time -v "$1" 2>&1 >/dev/null | awk -F': ' '/Maximum resident set size/ {print $2 * 1024}'
  fi
}
# Each program would pass 150 MB if cancelled frames kept their regions.
for program in resumable_cancel_releases resumable_generator_early_stop resumable_region_answer resumable_fallible_production; do
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/releases" "$FIXTURES/$program.elisa" > "$work/out.txt" 2>&1 || {
      fail "$program $level: rejected: $(head -1 "$work/out.txt")"; continue; }
    peak="$(peak_bytes "$work/releases")"
    [ -n "$peak" ] && [ "$peak" -lt 67108864 ] || fail "$program $level: peak $peak bytes, cancelled frames kept their regions"
  done
done

expect_refusal() {
  local program="$1" expected="$2" status=0
  "$ELISAC" -emit obj -o "$work/refused.o" "$FIXTURES/$program.elisa" > "$work/out.txt" 2>&1 || status=$?
  local actual
  actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" || true)"
  [ "$status" -ne 0 ] && [ "$actual" == "$expected" ] || fail "$program: rc=$status
  expected: $expected
  actual:   $actual"
}
expect_refusal resumable_install_shape.neg 'resumable_install_shape.neg.elisa:16: resumable handler "Twice" must be installed around a single `return helper(arguments)` statement, outside any other handler installation'
expect_refusal resumable_install_helper.neg 'resumable_install_helper.neg.elisa:23: resumable handler "Adding" cannot be installed around "numbers": the function has to perform the effect of the handler, and no other effect unless it installs a handler for it itself
resumable_install_helper.neg.elisa:27: resumable handler "Adding" cannot be installed around "plain": the function has to perform the effect of the handler, and no other effect unless it installs a handler for it itself'
expect_refusal resumable_resume_twice.neg 'resumable_resume_twice.neg.elisa:9: linear value "rest" cannot be used: usage facts were consumed by argument to call "Effects.resume"'
expect_refusal resumable_dropped.neg 'resumable_dropped.neg.elisa:8:5-8: linear value "rest" must be consumed before scope exit'
expect_refusal resumable_dropped_in_tuple.neg 'resumable_dropped_in_tuple.neg.elisa:9:9-13: linear value "held._0" must be consumed before scope exit'
expect_refusal resumable_resume_twice_in_tuple.neg 'resumable_resume_twice_in_tuple.neg.elisa:10: linear value "held._0" cannot be used: usage facts were consumed by argument to call "Effects.resume"'
expect_refusal resumable_dropped_in_optional.neg 'resumable_dropped_in_optional.neg.elisa:10:20-22: linear value "found" must be consumed before scope exit'
expect_refusal resumable_overwritten_in_optional.neg 'resumable_overwritten_in_optional.neg.elisa:10:9-16: linear value "waiting" must be consumed before it is overwritten'
expect_refusal resumable_dropped_in_struct.neg 'resumable_dropped_in_struct.neg.elisa:13:9-13: linear value "held.rest" must be consumed before scope exit'
expect_refusal resumable_dropped_in_enum.neg 'resumable_dropped_in_enum.neg.elisa:13:9-16: linear value "request.rest" must be consumed before scope exit
resumable_dropped_in_enum.neg.elisa:15:28-35: linear value "waiting" must be consumed before scope exit'
expect_refusal resumable_owned_tuple_twice.neg 'resumable_owned_tuple_twice.neg.elisa:22: linear value "held._0" cannot be used: usage facts were consumed by argument to call "consume"'
expect_refusal resumable_borrowed_capture.neg 'resumable_borrowed_capture.neg.elisa:12: resumable handler "Into" captures a reference or view, and its continuation can outlive the installation through its answer, a capture or a global; capture values only'
expect_refusal resumable_owned_capture.neg 'resumable_owned_capture.neg.elisa:11: resumable handler "Offset" captures a value that owns storage, such as an array, and its continuation can outlive the installation and that storage through its answer, a capture or a global; pass the value to the helper or send it with an operation, which copy it'
expect_refusal resumable_unique_argument.neg 'resumable_unique_argument.neg.elisa:27: "owned" in this resumable installation owns storage and has one owner, so it cannot be copied for a continuation that can outlive the installation through its answer, a capture or a global; build the value inside the helper'
expect_refusal resumable_borrowed_argument.neg 'resumable_borrowed_argument.neg.elisa:12: "count" in this resumable installation is or holds a reference or view, and its continuation can outlive the installation through its answer, a capture or a global; pass values only'
expect_refusal resumable_borrowed_field.neg 'resumable_borrowed_field.neg.elisa:17: "held" in this resumable installation is or holds a reference or view, and its continuation can outlive the installation through its answer, a capture or a global; pass values only'
# Both sides of the pipe are refused: what the producer sends and the reply the consumer gets.
expect_refusal resumable_borrowed_item.neg 'resumable_borrowed_item.neg.elisa:20: "item" in this resumable installation is or holds a reference or view, and its continuation can outlive the installation through its answer, a capture or a global; pass values only
resumable_borrowed_item.neg.elisa:24: "receive" in this resumable installation is or holds a reference or view, and its continuation can outlive the installation through its answer, a capture or a global; pass values only'
expect_refusal resumable_borrowed_module_answer.neg 'resumable_borrowed_module_answer.neg.elisa:13: resumable handler "Park" captures a reference or view, and its continuation can outlive the installation through its answer, a capture or a global; capture values only'
expect_refusal resumable_nested_growth.neg 'resumable_nested_growth.neg.elisa:21: a clause of this resumable installation, "Gather__told", grows storage that its capture "items" borrows, but a clause that goes on after its resume is continued where the region of that storage is unknown; resume in tail position or cancel in every clause'
expect_refusal resumable_fallible_resume.neg 'resumable_fallible_resume.neg.elisa:21: resumable handler "Doubling" is installed around a helper that can fail, so its clauses may continue the computation only by `return Effects::resume(...)` or `return Effects::proceed(...)` in tail position, where the installation raises the failure; cancel, or answer, otherwise'
expect_refusal resumable_null_for_value.neg 'resumable_null_for_value.neg.elisa:12:9-13: variable "clause answer" expects i64, got null'
expect_refusal resumable_other_type.neg 'resumable_other_type.neg.elisa:22: handler "Seen" operation "item" does not match the abstract operation signature'
expect_refusal resumable_effect_role_source.neg 'resumable_effect_role_source.neg.elisa:2:2-14: unknown function annotation @elisa_effect on "pretend"'

[ "$failures" -eq 0 ] || { echo "resumable effect smoke: $failures failure(s)" >&2; exit 1; }
echo "resumable effect smoke OK: deep, cancelled and mixed resumptions run at -O0 and -O2, cancellation releases owned regions, a failing producer raises through its installation, parked routines and pipes run in turns; misuse and escaping borrows are refused"
