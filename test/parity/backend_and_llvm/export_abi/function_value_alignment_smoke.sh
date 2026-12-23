#!/usr/bin/env bash
# On 32-bit x86 the low bit of a function value marks a closure. Its code may start at any
# byte, so every function defined for it must ask for an even address; a plain function at an
# odd one would be called as a closure. On other targets no function has the mark, wherever it
# starts. A lambda that captures nothing is a constant closure, allocated by nobody.
#
# Usage: test/parity/backend_and_llvm/export_abi/function_value_alignment_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/fixtures/function_value_tags/plain_and_capturing.elisa"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-function-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# expect_alignment TRIPLE WANTED: how many defined functions are aligned, `all` or `none`.
expect_alignment() {
  local defined aligned
  "$STAGE1" -emit llvm -target-triple "$1" -O0 -o "$WORK/tags.ll" "$FIXTURE" >"$WORK/out.txt" 2>&1 || {
    fail "not compiled for $1: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
    return
  }
  defined="$(grep -c '^define ' "$WORK/tags.ll" || true)"
  aligned="$(grep -c '^define .* align 2 ' "$WORK/tags.ll" || true)"
  [[ "$defined" -ge 5 ]] || fail "only $defined functions defined for $1"
  case "$2" in
    all) [[ "$aligned" -eq "$defined" ]] || fail "$aligned of $defined functions aligned for $1" ;;
    none) [[ "$aligned" -eq 0 ]] || fail "$aligned functions aligned needlessly for $1" ;;
  esac
}
# A lambda that captures nothing is one constant closure, and a lambda captures only the locals
# its body names: the program allocates the capturing lambda's environment and closure alone.
"$STAGE1" -emit llvm -O0 -o "$WORK/closures.ll" "$FIXTURE" >"$WORK/out.txt" 2>&1 || fail "no IR: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
allocations="$(grep -c 'call ptr @malloc' "$WORK/closures.ll" || true)"
constants="$(grep -c '^@lambda.closure[.0-9]* = private constant' "$WORK/closures.ll" || true)"
[[ "$allocations" -eq 2 ]] || fail "$allocations allocations for one capturing lambda, not 2"
[[ "$constants" -eq 1 ]] || fail "$constants constant closures for one lambda that captures nothing"

expect_alignment i686-unknown-linux-gnu all
expect_alignment x86_64-unknown-linux-gnu none
expect_alignment x86_64-apple-macosx14.0.0 none
expect_alignment aarch64-unknown-linux-gnu none

for level in O0 O2; do
  if ! "$STAGE1" -emit exe "-$level" -o "$WORK/tags" "$FIXTURE" >"$WORK/out.txt" 2>&1; then
    fail "not built at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
    continue
  fi
  status=0
  elisa_run_timeout 10 "$WORK/tags" || status=$?
  [[ "$status" -eq 0 ]] || fail "wrong result at $level (exit $status)"
done

[[ "$failures" -eq 0 ]] || exit 1
echo 'function value alignment smoke OK: 32-bit x86 functions leave the closure bit clear; capture-free lambdas allocate nothing'
