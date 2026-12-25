#!/usr/bin/env bash
# Runs every test below test/llvm, which check the LLVM passes one by one on small modules and
# compiled examples. ELISA_TEST_JOBS of them run at once, 2 unless it is set.
#
# Usage: test/parity/backend_and_llvm/llvm_pass_probes/llvm_pass_tests_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/scripts/platform.sh"  # the paths of LLVM
export ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
export LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
[ -x "$LLVM_CONFIG" ] || { echo "llvm pass tests smoke FAIL: no llvm-config at $LLVM_CONFIG" >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/llvm-pass-tests.XXXXXX")"
trap 'rm -rf "$work"' EXIT
export REPO_ROOT WORK="$work"

# Leaves NAME.failed, with the end of what it printed, for a test that fails.
run_test() {
  local output="$WORK/$(basename "$1" .py)"
  source "$REPO_ROOT/test/parity/shared/run_timeout.sh"
  elisa_run_timeout 180 python3 "$1" > "$output.txt" 2>&1 || { echo "FAIL $1"; tail -3 "$output.txt" | cut -c1-600; } > "$output.failed"
}
export -f run_test

cd "$REPO_ROOT"
find test/llvm -name 'test_*.py' | sort > "$work/tests"
[ -s "$work/tests" ] || { echo "llvm pass tests smoke FAIL: no tests below test/llvm" >&2; exit 1; }
xargs -P "${ELISA_TEST_JOBS:-2}" -I{} bash -c 'run_test "$1"' _ {} < "$work/tests"
grep -h "^SKIP\|: skipped" "$work"/*.txt | sort | uniq -c || true
if compgen -G "$work/*.failed" > /dev/null; then
  cat "$work"/*.failed >&2
  echo "llvm pass tests smoke FAIL: $(ls "$work"/*.failed | wc -l | tr -d ' ') of $(wc -l < "$work/tests" | tr -d ' ') tests" >&2
  exit 1
fi
echo "llvm pass tests smoke PASS: $(wc -l < "$work/tests" | tr -d ' ') tests"
