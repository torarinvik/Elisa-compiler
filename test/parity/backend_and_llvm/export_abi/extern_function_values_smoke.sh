#!/usr/bin/env bash
# A C function used as a value. A C compiler may start an x86 function at any address, an odd
# one included, and none may make it look like a closure. On 32-bit x86, where the low bit marks
# a closure, the value must be the address of a forwarding function. Direct calls, and all other
# targets, use the C function itself. Functions whose effects LLVM knows, such as floor, must
# give their results as values too.
#
# Usage: test/parity/backend_and_llvm/export_abi/extern_function_values_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/fixtures/function_value_tags/extern_functions.elisa"
C_FUNCTIONS="${FIXTURE%.elisa}.c"
LIBRARY_FIXTURE="${FIXTURE%/*}/library_functions.elisa"
ODD_FIXTURE="${FIXTURE%/*}/odd_addresses.elisa"
FORWARDER='@__elisa_extern_value\.'
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-extern-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# emit KIND TRIPLE LEVEL OUTPUT [SOURCE]
emit() {
  "$STAGE1" -emit "$1" -target-triple "$2" "-$3" -o "$4" "${5:-$FIXTURE}" >"$WORK/out.txt" 2>&1 && return
  fail "no $1 for $2 at $3: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
  return 1
}

triple=i686-unknown-linux-gnu
if emit llvm "$triple" O0 "$WORK/values.ll"; then
  for name in c_add_one c_add_many c_triple c_triple_wide c_add_floats c_weigh c_ramp; do
    defined="$(grep -cE "^define linkonce [^@]+ ${FORWARDER}$name\(\.\.\.\) .*align 2 " "$WORK/values.ll" || true)"
    [[ "$defined" -eq 1 ]] || fail "$defined aligned forwarders of $name for $triple, want 1"
    ! grep -q "ptr @$name\b" "$WORK/values.ll" || fail "the address of $name itself is still used for $triple"
  done
  grep -q 'call i32 @c_add_one(i32 1)' "$WORK/values.ll" || fail "a direct call does not reach c_add_one itself for $triple"
  ! grep -q "${FORWARDER}c_odd_addresses" "$WORK/values.ll" || fail "a function that is only called has a forwarder for $triple"
fi
for triple in x86_64-unknown-linux-gnu x86_64-apple-macosx14.0.0 x86_64-w64-windows-gnu aarch64-unknown-linux-gnu arm64-apple-macosx14.0.0; do
  emit llvm "$triple" O0 "$WORK/values.ll" || continue
  ! grep -q "$FORWARDER" "$WORK/values.ll" || fail "an extern function is forwarded needlessly for $triple"
done

# Functions at odd addresses, and closures, on every way between Elisa and C.
# run_odd_addresses TRIPLE CLANG_FLAGS...
run_odd_addresses() {
  local triple="$1" level status
  for level in O0 O2; do
    emit obj "$triple" "$level" "$WORK/odd.o" "$ODD_FIXTURE" || continue
    if ! clang "${@:2}" -o "$WORK/odd" "${ODD_FIXTURE%.elisa}.c" "$WORK/odd.o" >"$WORK/out.txt" 2>&1; then
      fail "the functions at odd addresses do not link for $triple at $level: $(head -1 "$WORK/out.txt")"
      continue
    fi
    status=0
    elisa_run_timeout 10 "$WORK/odd" || status=$?
    [[ "$status" -eq 0 ]] || fail "a function at an odd address or a closure goes wrong for $triple at $level (exit $status)"
  done
}
if [[ "$ELISA_HOST_OS" == Darwin && "$(uname -m)" == arm64 ]]; then
  run_odd_addresses arm64-apple-macosx14.0.0 -arch arm64 -mmacosx-version-min=14.0
fi

# Run the program where x86 code runs: on an x86 host, or on a Mac with Rosetta.
triple=""
target_flags=()
if [[ "$ELISA_HOST_OS" == Darwin ]] && arch -x86_64 /usr/bin/true 2>/dev/null; then
  triple=x86_64-apple-macosx14.0.0
  target_flags=(-arch x86_64 -mmacosx-version-min=14.0)
elif [[ "$ELISA_HOST_OS" == Linux && "$(uname -m)" == x86_64 ]]; then
  triple=x86_64-unknown-linux-gnu
  target_flags=(-no-pie)
fi
if [[ -n "$triple" ]]; then
  run_odd_addresses "$triple" "${target_flags[@]}"
  for level in O0 O2; do
    emit obj "$triple" "$level" "$WORK/values.o" || continue
    if ! clang "${target_flags[@]}" -Oz -o "$WORK/values" "$C_FUNCTIONS" "$WORK/values.o" >"$WORK/out.txt" 2>&1; then
      fail "not linked at $level: $(head -1 "$WORK/out.txt")"
      continue
    fi
    status=0
    elisa_run_timeout 10 "$WORK/values" || status=$?
    [[ "$status" -eq 0 ]] || fail "wrong result at $level (exit $status)"
  done
  for level in O0 O1 O2 O3; do
    emit obj "$triple" "$level" "$WORK/library.o" "$LIBRARY_FIXTURE" || continue
    if ! clang "${target_flags[@]}" -o "$WORK/library" "$WORK/library.o" -lm >"$WORK/out.txt" 2>&1; then
      fail "the C library's functions do not link at $level: $(head -1 "$WORK/out.txt")"
      continue
    fi
    status=0
    elisa_run_timeout 10 "$WORK/library" || status=$?
    [[ "$status" -eq 0 ]] || fail "a function of the C library gives a wrong result as a value at $level (exit $status)"
  done
else
  echo 'note: this host runs no x86 programs; only the emitted code was checked'
fi

[[ "$failures" -eq 0 ]] || exit 1
echo 'extern function values smoke OK: C functions at odd addresses are not taken for closures'
