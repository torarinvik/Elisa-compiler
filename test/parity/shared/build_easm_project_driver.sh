#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Build build/easm_project_driver, the Stage0-compiled driver the easm smokes run, fresh and
# race-free. Sourced or executed; expects REPO_ROOT (or derives it).
#
# Any number of easm smokes may call this at once. It has the shape of build_emit_native.sh:
# nothing to do when the driver is newer than every input, otherwise build under private
# names and publish with one mv, so a concurrent reader sees the old driver or the new one.
REPO_ROOT="${REPO_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)}"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
ELISACORE_BIN="${ELISACORE_BIN:-$ELISA_CORE/compiler/bin/elisac}"
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
EASM_PROJECT_DRIVER="$REPO_ROOT/build/easm_project_driver"
mkdir -p "$REPO_ROOT/build"

_epd_fresh=""
if [[ -x "$EASM_PROJECT_DRIVER" ]]; then
  _epd_fresh=1
  for _epd_input in "$REPO_ROOT/test/breadth/easm_project_driver.elisa" "$ELISACORE_BIN"; do
    [[ -e "$_epd_input" && "$_epd_input" -nt "$EASM_PROJECT_DRIVER" ]] && _epd_fresh=""
  done
  # The driver includes compiler sources, so any of those changing makes it stale.
  source "$REPO_ROOT/test/parity/shared/closure_freshness.sh"
  if [[ -n "$_epd_fresh" ]] && newer_than_closure "$EASM_PROJECT_DRIVER" "$REPO_ROOT/test/breadth/easm_project_driver.elisa"; then
    _epd_fresh=""
  fi
fi
if [[ -n "$_epd_fresh" ]]; then
  return 0 2>/dev/null || exit 0
fi

_epd_work="$(mktemp -d "$EASM_PROJECT_DRIVER.build.XXXXXXXX")"
_epd_fail() {
  echo "build_easm_project_driver: $1" >&2
  [[ -f "$_epd_work/build.log" ]] && sed -n '1,30p' "$_epd_work/build.log" >&2
  rm -rf "$_epd_work"
}
if ! "$ELISACORE_BIN" -emit obj -O2 -o "$_epd_work/driver.o" "$REPO_ROOT/test/breadth/easm_project_driver.elisa" 2>"$_epd_work/build.log"; then
  _epd_fail "Stage0 could not compile test/breadth/easm_project_driver.elisa"
  return 1 2>/dev/null || exit 1
fi
# The optional hooks a real link resolves to the compiler's weak fallbacks; without them the
# link fails on _elisa_profile_* (the arena calls the profiler ABI unconditionally).
source "$REPO_ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$_epd_work" "$REPO_ROOT"
_epd_libdir="$("$LLVM_CONFIG" --libdir)"
if ! "${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}" -o "$_epd_work/driver" "$_epd_work/driver.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" \
    -L"$_epd_libdir" $ELISA_LLVM_LIBS $ELISA_LINK_EXE_FLAGS -Wl,-rpath,"$_epd_libdir" 2>"$_epd_work/build.log"; then
  _epd_fail "the easm project driver did not link"
  return 1 2>/dev/null || exit 1
fi
mv -f "$_epd_work/driver" "$EASM_PROJECT_DRIVER"
rm -rf "$_epd_work"
