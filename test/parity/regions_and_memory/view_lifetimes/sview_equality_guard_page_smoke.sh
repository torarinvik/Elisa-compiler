#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
BASELINE="${ELISA_SVIEW_BASELINE:-${ELISACORE_BIN:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}}"
CANDIDATE="${ELISA_SVIEW_CANDIDATE:-$ROOT/bin/elisac-stage1}"
CLANG="${ELISA_CLANG:-$(command -v clang || true)}"
FIXTURE="$ROOT/test/bench/codegen_perf/programs/text_views/sview_guard_page.elisa"
C_SOURCE="$ROOT/test/bench/codegen_perf/programs/text_views/sview_guard_page.c"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-sview-guard.XXXXXX")"
source "$ROOT/test/parity/shared/control_artifacts.sh"
elisa_control_artifacts "$WORK"

[[ -x "$BASELINE" ]] || { echo "missing baseline compiler: $BASELINE" >&2; exit 2; }
[[ -x "$CANDIDATE" ]] || { echo "missing candidate compiler: $CANDIDATE" >&2; exit 2; }
[[ -x "$CLANG" ]] || { echo "missing clang: $CLANG" >&2; exit 2; }

# Enforce source freshness wherever these products belong to a compiler checkout.
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$BASELINE"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$CANDIDATE"

# The parity gate hands every smoke one runtime object, built with the candidate. The
# fixture includes the runtime source, so each object carries its own Elisa runtime and
# links only the shared C helpers from that object. Name both choices explicitly, as the
# resolver asks, unless the caller already did. Run on its own, the smoke uses the
# runtime object the Stage1 build leaves, as the gate does.
if [[ -z "${ELISA_SVIEW_BASELINE_RUNTIME:-}${ELISA_SVIEW_CANDIDATE_RUNTIME:-}" ]]; then
    runtime_object="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
    : "${ELISA_SVIEW_BASELINE_RUNTIME:=$runtime_object}"
    : "${ELISA_SVIEW_CANDIDATE_RUNTIME:=$runtime_object}"
    export ELISA_SVIEW_BASELINE_RUNTIME ELISA_SVIEW_CANDIDATE_RUNTIME
fi
unset ELISA_RUNTIME_OBJ
source "$ROOT/scripts/compiler_regression_tests/sview_guard_page_runtime_inputs.sh"
sview_guard_page_resolve_runtimes "$ROOT" "$BASELINE" "$CANDIDATE"

case "$(uname -s)" in
  Darwin) LINK_FLAGS=(-Wl,-dead_strip) ;;
  # The fixture's own runtime comes first and is the one in use, as on macOS, whose linker
  # drops the second without being asked.
  Linux) LINK_FLAGS=(-Wl,--gc-sections -Wl,--allow-multiple-definition -no-pie) ;;
  *) echo "unsupported guard-page host: $(uname -s)" >&2; exit 2 ;;
esac

"$BASELINE" -emit obj -O2 -o "$WORK/baseline.o" "$FIXTURE"
"$CANDIDATE" -emit obj -O2 -o "$WORK/candidate.o" "$FIXTURE"
"$CLANG" "${LINK_FLAGS[@]}" -o "$WORK/baseline" "$WORK/baseline.o" "$SVIEW_BASELINE_RUNTIME" "$C_SOURCE"
"$CLANG" "${LINK_FLAGS[@]}" -o "$WORK/candidate" "$WORK/candidate.o" "$SVIEW_CANDIDATE_RUNTIME" "$C_SOURCE"
"$WORK/baseline"
"$WORK/candidate"
echo "sview guard-page baseline/candidate parity OK"
