#!/usr/bin/env bash
# The adversarial differential oracle, as a GATE check.
#
# It generates small programs in shapes the compiler's own source never uses, builds each with
# BOTH compilers, links, runs, and compares exit codes. That last property is why it belongs in
# the gate rather than in a drawer: a byte-identical gen3 fixpoint proves stage1 reproduces the
# COMPILER, and every generation skips a construct the compiler never writes, identically. Five
# real defects have been found this way that a green gate could not see — two of them silent
# wrong answers (a `when` default row that shadowed later rows; `defer` dropped when a `-> void`
# function fell off the end).
#
# MISMATCH / DECLINE / PERMISSIVE are all ratcheted at zero by the tester itself, and so are
# O2_MISMATCH / O2_DECLINE: every program that agrees at -O0 is compiled again through the real
# `default<O2>` pipeline and re-run, because optimisation must never change an answer and a
# miscompile that only appears optimised is invisible to every other check here (the missing
# module datalayout was exactly that shape).
#
# gate-shards: 8 — the gate runs this check as 8 checks (more on a wide pool), each over its
# share of the generated programs; every ratcheted bucket is held at zero, so each shard's
# verdict is exact.
set -uo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ] || { echo "adversarial_differential FAIL: no stage1 binary" >&2; exit 1; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" || exit $?
ELISA_CORE_ROOT="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
STAGE0_BIN="${ELISACORE_BIN:-$ELISA_CORE_ROOT/compiler/bin/elisac}"
[ -x "$STAGE0_BIN" ] || { echo "adversarial_differential FAIL: no stage0" >&2; exit 1; }
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0_BIN" || exit $?
[ -f "$ROOT/build/runtime/elisacore_runtime.o" ] || { echo "adversarial_differential FAIL: no runtime object" >&2; exit 1; }

out="$(REPO_ROOT="$ROOT" \
    ELISA_ADV_LIBRARY_PATH_SET="${LIBRARY_PATH+x}" ELISA_ADV_LIBRARY_PATH_VALUE="${LIBRARY_PATH-}" \
    ELISA_ADV_SDKROOT_SET="${SDKROOT+x}" ELISA_ADV_SDKROOT_VALUE="${SDKROOT-}" \
    "${ELISA_TOOL_PYTHON:-python3}" "$ROOT/test/breadth/adversarial_differential.py" 2>&1)"
status=$?
if [ "$status" -ne 0 ]; then
    echo "$out" >&2
    echo "adversarial_differential FAILED: see MISMATCH / DECLINE / PERMISSIVE rows above" >&2
    exit 1
fi
echo "adversarial_differential OK: $(echo "$out" | grep '^adversarial:' | sed 's/^adversarial: //')"
