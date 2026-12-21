#!/usr/bin/env bash
# A module's struct const read from outside the module compiles and holds its value.
#
# `Module::NAME` naming a struct const was declined at every use outside the module
# ("field expression"), and a `global` whose starting value was a module's struct const was
# declined whether the module, another module or the top of the file declared the global
# ("global initializer"). The same const read inside its own module compiled.
#
# The fixture checks every value itself and exits with the number of the first check that
# failed. stage1 only: stage0 has no struct consts.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WRAPPER="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/modules_and_visibility/module_namespacing/module_const_struct_read_outside.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-module-const-struct.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in -O0 -O2; do
    bash "$WRAPPER" "$level" -emit exe -o "$WORK/probe" "$SOURCE" >"$WORK/build.log" 2>&1 || {
        echo "module const struct read outside smoke FAILED: stage1 $level cannot build the fixture: $(grep -v 'warning:' "$WORK/build.log" | head -5)" >&2
        exit 1
    }
    "$WORK/probe" || { echo "module const struct read outside smoke FAILED at $level: check $? did not hold" >&2; exit 1; }
done
echo "module const struct read outside smoke OK"
