#!/usr/bin/env bash
# Hello world prints its line and exits 0 at -O0 and -O2, with and without debug information.
# With debug information the runtime is compiled into the program, and its region release once
# got a region of its own: it called itself until the stack ran out.
#
# Usage: test/parity/runtime_library/runtime_object_and_profiler/hello_world_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/hello-world.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cat > "$work/hello.elisa" <<'PROGRAM'
include "std:elisacore_runtime.elisa"

def main() -> i64:
    print("Hello, world!")
    0
PROGRAM
for flags in "-O0" "-O2" "-O0 -g" "-O2 -g"; do
  # shellcheck disable=SC2086  # FLAGS holds separate options.
  "$ELISAC" $flags -emit exe -o "$work/hello" "$work/hello.elisa" > "$work/log" 2>&1 || { echo "hello world smoke FAIL: $flags: rejected: $(head -1 "$work/log")" >&2; exit 1; }
  status=0; output="$("$work/hello")" || status=$?
  [ "$status" -eq 0 ] && [ "$output" = "Hello, world!" ] || { echo "hello world smoke FAIL: $flags: exited $status, printed '$output'" >&2; exit 1; }
done
echo "hello world smoke OK: it prints and exits 0 at -O0 and -O2, with and without debug information"
