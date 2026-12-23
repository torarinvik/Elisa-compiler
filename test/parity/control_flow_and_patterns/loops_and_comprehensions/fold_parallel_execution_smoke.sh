#!/usr/bin/env bash
# Exercise the parallel fold's map/reduce callbacks with the full source runtime.
# Only Stage1 takes a parallel fold whose accumulator has a written type.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/scripts/platform.sh"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-fold-parallel.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM HUP
bash "$REPO_ROOT/scripts/write_profiler_hook_fallbacks.sh" --host-callbacks > "$work/hooks.c"
link_flags=()
[[ "$(uname -s)" == Darwin ]] && link_flags=(-Wl,-undefined,dynamic_lookup)
check() {
    local compiler="$1" opt="$2" program="$3" output="$work/$1-$2-$3"
    local source="$REPO_ROOT/test/fixtures/loops_and_comprehensions/$program.elisa" build=(bash "$REPO_ROOT/scripts/elisac_stage1.sh")
    [[ "$compiler" == stage0 ]] && build=("$ELISACORE_BIN")
    "${build[@]}" "$opt" -emit obj -o "$output.o" "$source" >"$output.log" 2>&1 &&
        clang -fno-builtin $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS "${link_flags[@]}" "$output.o" "$work/hooks.c" -o "$output" >>"$output.log" 2>&1 ||
        { printf '%s %s cannot build %s: %s\n' "$compiler" "$opt" "$program" "$(grep -v 'warning:' "$output.log" | head -3)" >&2; exit 1; }
    "$output" || { rc=$?; printf '%s %s %s exited %s\n' "$compiler" "$opt" "$program" "$rc" >&2; exit 1; }
}
for opt in -O0 -O2; do
    check stage0 "$opt" fold_parallel
    check stage1 "$opt" fold_parallel
    check stage1 "$opt" fold_parallel_typed
done
printf 'parallel fold execution parity OK at -O0 and -O2\n'
