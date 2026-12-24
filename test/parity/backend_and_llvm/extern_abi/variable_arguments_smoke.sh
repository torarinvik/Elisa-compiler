#!/usr/bin/env bash
# The standard library's formatting reads the arguments of a C function twice. C has `va_copy` and
# `va_end` only as macros, so an object that calls them as functions does not link on Linux. This
# links without the driver and with nothing but the profiler's hooks beside the objects.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-variable-arguments.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "variable arguments smoke FAIL: $1" >&2; exit 1; }

cat >"$WORK/format.elisa" <<'ELISA'
include "std:arena.elisa"

extern puts(value: u8&) -> i32

# Formats the arguments of a C function; the C side of this test calls it.
def print_formatted_implementation(format: u8&, arguments: void&) -> void can[Abort.Panic, Atomics, Console, Global, Memory, Unsafe]:
    texts: mutable Arena = zeroed
    can Global{Read,Write}:
        _ = puts(arena_vsprintf(&texts, format, arguments.cast[va_list]))
        arena_free(&texts)

export fn print_formatted(format: u8&, arguments: void&) -> void = print_formatted_implementation
ELISA
cat >"$WORK/caller.c" <<'C'
/* Passes the arguments of a C function on to the standard library's formatting. More arguments
   than registers, whole and fractional, so that both parts of the record are read twice. */
#include <stdarg.h>

extern void print_formatted(const char *format, va_list arguments);

static void print(const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    print_formatted(format, arguments);
    va_end(arguments);
}

int main(void) {
    print("%d %s %d %.2f %d %d %d %ld %d %.1f", 7, "eleven", 19, 2.5, 4, 5, 6, 123456789012L, 8, 9.5);
    return 0;
}
C

export ELISACORE_STD_INTERNALS=1  # the test names an Arena
link_flags=(-lm)
[[ "$ELISA_HOST_OS" == Linux ]] && link_flags+=(-no-pie -lpthread)
bash "$ROOT/scripts/write_profiler_hook_fallbacks.sh" >"$WORK/hooks.c"
for level in -O0 -O2; do
    "$STAGE1" -emit obj "$level" -o "$WORK/format.o" "$WORK/format.elisa" >"$WORK/build.log" 2>&1 || {
        grep -v 'warning:' "$WORK/build.log" | head -20 >&2
        fail "the program does not compile at $level"
    }
    if nm -u "$WORK/format.o" | grep -E '_?va_(copy|end)$' >&2; then fail "the object needs a macro of C at $level"; fi
    "${ELISA_CLANG:-clang}" "$level" -o "$WORK/program" "$WORK/caller.c" "$WORK/hooks.c" "$WORK/format.o" "${link_flags[@]}" ||
        fail "the program does not link at $level"
    printed="$("$WORK/program")"
    [[ "$printed" == "7 eleven 19 2.50 4 5 6 123456789012 8 9.5" ]] || fail "printed at $level: $printed"
done

# A `va_list` is one pointer large only on some targets. Where it is larger, an Elisa function that
# starts to read its own variable arguments must not compile; elsewhere it must work.
definition="$ROOT/test/fixtures/backend/foreign_interface/variadic_definition.elisa"
if [[ "$ELISA_HOST_OS" == Darwin && "$(uname -m)" == arm64 ]]; then
    "$STAGE1" -emit obj -o "$WORK/definition.o" "$definition" >"$WORK/definition.log" 2>&1 || fail "an Elisa function with variable arguments does not compile"
    "${ELISA_CLANG:-clang}" -o "$WORK/definition" "$WORK/hooks.c" "$WORK/definition.o" "${link_flags[@]}"
    [[ "$("$WORK/definition")" == "value=42 word=hello" ]] || fail "an Elisa function reads its variable arguments wrongly"
else
    if "$STAGE1" -emit obj -o "$WORK/definition.o" "$definition" >"$WORK/definition.log" 2>&1; then fail "an Elisa function with variable arguments compiles"; fi
    grep -q "reads C's variable arguments" "$WORK/definition.log" || fail "the refusal does not name the variable arguments"
fi
echo "variable arguments smoke OK"
