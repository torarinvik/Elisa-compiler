#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A broken `requires` stops the program at every optimization level, with the message and the exit
# of -O0, and also where the call comes from C or Python. Stage0 leaves it out above -O0.
#
# `assert` and `ensure` are left out above -O0 unless ELISACORE_FORCE_CONTRACTS is set
# (void_return_ensure_smoke.sh), except for the tests of an `assert` that a proof relies on
# (proven_optional_values_smoke.sh). A clause that calls a ghost function is never computed.
set -euo pipefail
unset ELISACORE_FORCE_CONTRACTS

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/repro/contracts_and_refinements/requires_while_running"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/requires-every-level.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "requires at every level smoke FAIL: $1" >&2; exit 1; }

# The arguments of a command must make the program end with STATUS.
expect_status() {
    local expected="$1" what="$2" status=0
    shift 2
    ("$@") >"$WORK/output" 2>&1 || status=$?
    [[ "$status" == "$expected" ]] || fail "$what ends with $status, not $expected: $(cat "$WORK/output")"
}

# The panic must name the clause in the function NAME of FILE.
expect_clause() {
    local file="$1" name="$2" line
    line="$(awk -v start="def $name(" 'index($0, start) == 1 { inside = 1 } inside && /requires / { print NR; exit }' "$FIXTURES/$file")"
    grep -Fq "$file:$line" "$WORK/output" && grep -Fq 'precondition failed' "$WORK/output" ||
        fail "the message of $name does not name line $line: $(cat "$WORK/output")"
}

for level in 0 1 2 3; do
    bash "$STAGE1" "-O$level" -emit exe -o "$WORK/clauses" "$FIXTURES/clauses.elisa" >"$WORK/build.log" 2>&1 ||
        fail "clauses.elisa does not build at -O$level: $(cat "$WORK/build.log")"
    expect_status 0 "-O$level, no clause broken," "$WORK/clauses"
    arguments=()
    for name in by_number by_null by_bound by_each by_field by_call; do
        arguments+=("$name")
        expect_status 134 "-O$level, $name broken," "$WORK/clauses" "${arguments[@]}"
        expect_clause clauses.elisa "$name"
    done

    bash "$STAGE1" "-O$level" -emit exe -o "$WORK/ghost" "$FIXTURES/ghost_clause.elisa" >"$WORK/build.log" 2>&1 ||
        fail "ghost_clause.elisa does not build at -O$level: $(cat "$WORK/build.log")"
    expect_status 0 "-O$level, a clause that calls a ghost function," "$WORK/ghost"
done

cat >"$WORK/caller.c" <<'CASE'
#include <stdint.h>
int64_t share_of(int64_t total, int64_t parts);
int main(int argument_count, char **arguments) {
    (void)arguments;
    return (int)share_of(6, 2 - argument_count) - 6;
}
CASE
bash "$STAGE1" -O2 -emit obj -o "$WORK/exported.o" "$FIXTURES/exported.elisa" >"$WORK/build.log" 2>&1 ||
    fail "exported.elisa does not build: $(cat "$WORK/build.log")"
"$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/caller" "$WORK/caller.c" "$WORK/exported.o" "$RUNTIME"
expect_status 0 "the call from C" "$WORK/caller"
expect_status 134 "the broken call from C" "$WORK/caller" once
expect_clause exported.elisa share

if [[ -x "$PYTHON_BIN" && -x "$PYTHON_CONFIG" ]]; then
    suffix="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("EXT_SUFFIX"))')"
    PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
        bash "$STAGE1" -O2 -emit pymodule-so -o "$WORK/requires_exported$suffix" "$FIXTURES/exported.elisa" >"$WORK/build.log" 2>&1 ||
        fail "exported.elisa does not build for Python: $(cat "$WORK/build.log")"
    export PYTHONPATH="$WORK"
    expect_status 0 "the call from Python" "$PYTHON_BIN" -P -c 'import requires_exported as module; assert module.share(6, 2) == 3'
    expect_status 134 "the broken call from Python" "$PYTHON_BIN" -P -c 'import requires_exported as module; module.share(6, 0)'
    expect_clause exported.elisa share
else
    echo "  no Python to build a module for: the call from Python was not run"
fi
echo "requires at every level smoke OK: six kinds of clause at -O0 to -O3, and calls from C and Python"
