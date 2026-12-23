#!/usr/bin/env bash
# `-emit test` PARITY: compile the unit once, run each selected `@test` in its OWN
# process, and report RUN/OK/SKIPPED/PANIC/SUMMARY exactly as stage0 does.
#
# What is compared, and what is NOT:
#
#   * The PASS, SKIP, FILTER, NO-TESTS and SUMMARY paths are demanded BYTE-IDENTICAL,
#     including the exit status (1 when anything failed or nothing matched).
#   * A PANICKING test is compared in full EXCEPT for the symbolized backtrace frames,
#     whose raw addresses differ between two builds of the same program — so no two runs
#     agree byte-for-byte, let alone two compilers — and for the stream each line came
#     through. A stage0 program writes the panic's message to its standard output, a stage1
#     program to its standard error output, and the runner replays the two apart. Everything
#     else on that path is deterministic and IS compared: the classification line, the
#     replayed `panic at FILE:LINE:COL: MESSAGE`, and the `[ ACTIVE   ]` line the shim writes.
#
#     That the panic TEXT is comparable at all is new. stage1 used to lower `panic` to a
#     bare `abort()`, so a panicking program died silently and there was nothing to
#     replay; the report is now emitted, and this case is what holds it.
#
# The signal name is the part most likely to regress: system() runs the command through
# `/bin/sh -c`, which reports a signalled child as a NORMAL exit with code 128+N. Reading
# the wait status' low byte finds no signal at all and prints ` (exit 134)` where stage0
# prints ` (signal abort trap)`, or ` (signal aborted)` on Linux. The panic case below is what
# catches that.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/stage0_programs.sh"

WORK="$(mktemp -d)" || exit 1
# macOS temporary directories may be spelled with or without /private.
# Both compilers must receive the physical path for the panic text check.
WORK="$(cd -- "$WORK" && pwd -P)" || exit 1
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

same=0
differ=0

# Compare stdout AND exit status, byte for byte.
compare() {
    local label="$1"; local src="$2"; shift 2
    local s0 s1 rc0 rc1
    s0="$("$ELISACORE_BIN" -emit test "$@" "$src" </dev/null 2>"$WORK/stage0.stderr")"; rc0=$?
    s1="$(bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$@" "$src" 2>"$WORK/stage1.stderr")"; rc1=$?
    if [ "$s0" = "$s1" ] && [ "$rc0" = "$rc1" ]; then
        same=$((same + 1))
    else
        differ=$((differ + 1))
        echo "DIFF: $label (stage0 rc=$rc0, stage1 rc=$rc1)"
        diff <(printf '%s\n' "$s0") <(printf '%s\n' "$s1") | head -10
    fi
}

# A program whose one test must pass when the product builds and runs it. The expected report
# is written here, so Stage0 does not compile the program to say what it should be.
passes_one_test() {
    local label="$1" src="$2" report status
    report="$(bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$src" 2>"$WORK/stage1.stderr")"; status=$?
    if [[ "$status" -eq 0 ]] && grep -Eq '^\[ SUMMARY +\] 1 test\(s\) selected; passed=1 skipped=0 failed=0$' <<<"$report"; then
        same=$((same + 1))
    else
        differ=$((differ + 1))
        echo "FAIL: $label must pass exactly one test (stage1 rc=$status)"
        printf '%s\n' "$report" | tail -6
        tail -n 6 "$WORK/stage1.stderr" >&2
    fi
}

# The lines of a report, sorted, without the headers that say which stream they came through.
# A backtrace frame carries raw addresses. It reads `    <n>   <image>   0x...  <symbol> + <off>`
# on macOS and `    <image>(<symbol>+<off>)[0x...]` on Linux; collapse each to a marker so their
# PRESENCE and COUNT still have to match while their contents do not.
merged_lines() {
    sed -E -e '/^\[ STD(OUT|ERR) +\] /d' -e 's/^ +[0-9]+ +[^ ]+ +0x[0-9a-f]+ .*/    <frame>/' \
        -e 's/^ +\/[^ ]*\[0x[0-9a-f]+\]$/    <frame>/' | LC_ALL=C sort
}

# Compare everything of a panicking run but its frames and the streams (see merged_lines).
compare_modulo_backtrace() {
    local label="$1"; local src="$2"; shift 2
    local s0 s1 rc0 rc1
    s0="$(with_stage0_panic_text "$ELISACORE_BIN" -emit test "$@" "$src" </dev/null 2>/dev/null | merged_lines)"; rc0=$?
    s1="$(bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$@" "$src" 2>/dev/null | merged_lines)"; rc1=$?
    if [ "$s0" = "$s1" ] && [ "$rc0" = "$rc1" ]; then
        same=$((same + 1))
    else
        differ=$((differ + 1))
        echo "DIFF: $label (stage0 rc=$rc0, stage1 rc=$rc1)"
        diff <(printf '%s\n' "$s0") <(printf '%s\n' "$s1") | head -10
    fi
}

cat > "$WORK/pass.elisa" <<'EOF'
@test
def checks_one() -> void:
    return

@test
def checks_two() -> void:
    return

def helper(a: i64) -> i64:
    return a
EOF

cat > "$WORK/skip.elisa" <<'EOF'
@test
def runs() -> void:
    return

@test
@skip
def skipped_case() -> void:
    return
EOF

# Tests inside modules, nested ones included, are called through their module path;
# the report shows the bare name.
cat > "$WORK/modules.elisa" <<'EOF'
module Solo:
    @test
    def inner() -> void:
        return

module Outer:
    module Inner:
        @test
        def nested() -> void:
            return

@test
def top_level() -> void:
    return
EOF

cat > "$WORK/none.elisa" <<'EOF'
def helper(a: i64) -> i64:
    return a
EOF

cat > "$WORK/panic.elisa" <<'EOF'
@test
def passes() -> void:
    return

@test
def explodes() -> void can[Abort.Panic]:
    panic("boom")
EOF

# A resumable handler stops an unbounded producer. The test runner must lower handlers just
# as an ordinary build does.
{
    sed '/^def main/,$d' "$REPO_ROOT/test/fixtures/effects/handler_declarations/generic_handler_resumable.elisa"
    cat <<'EOF'
@test
def stops_unbounded_producers() -> void can[Abort.Panic]:
    assert numbers_taken() == 10
    assert flags_taken() == 1
EOF
} > "$WORK/resumable.elisa"

compare "resumable handler"   "$WORK/resumable.elisa"
compare "all pass"            "$WORK/pass.elisa"
compare "filter exact"        "$WORK/pass.elisa" -filter checks_one
compare "filter substring"    "$WORK/pass.elisa" -filter checks
compare "filter suffix"       "$WORK/pass.elisa" -filter one
compare "filter no match"     "$WORK/pass.elisa" -filter zzzz
compare "no @test at all"     "$WORK/none.elisa"
compare "module tests"        "$WORK/modules.elisa"
compare "module test filtered" "$WORK/modules.elisa" -filter nested
compare "skipped"             "$WORK/skip.elisa"
compare "skipped, filtered"   "$WORK/skip.elisa" -filter skipped
# This regression parses compiler ASTs and then traverses them through Semantic. An @test
# must be a plain C-callable entry point while creating its AST store in its own frame.
python3 "$REPO_ROOT/test/proofs/semantic_ownership/borrows_and_aliases/check_readonly_ref_generic_owner_identity.py"
passes_one_test "compiler AST store and readonly lookup" "$REPO_ROOT/test/parity/driver_and_tooling/emit_parity/readonly_lookup_smoke.elisa"

# The failure path: everything but frames and streams (see the header).
compare_modulo_backtrace "panic"               "$WORK/panic.elisa"
compare_modulo_backtrace "panic, filtered out" "$WORK/panic.elisa" -filter passes

# stage0 refuses -o; so must stage1.
reject=0
if bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test -o "$WORK/out" "$WORK/pass.elisa" >/dev/null 2>&1; then
    echo "REJECT: -emit test accepted -o, stage0 refuses it"; reject=1
fi

# A program that does not ANALYSE must not be run: stage0 gates every semantic report
# mode, exits 1 and prints no test output at all.
cat > "$WORK/broken.elisa" <<'EOF'
@test
def checks() -> void:
    return

def bad() -> i64:
    return undefined_name()
EOF
"$ELISACORE_BIN" -emit test "$WORK/broken.elisa" </dev/null >/dev/null 2>&1; rc0=$?
bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$WORK/broken.elisa" >/dev/null 2>&1; rc1=$?
if [ "$rc0" != "$rc1" ]; then
    echo "DIFF: rejected program — stage0 rc=$rc0, stage1 rc=$rc1"; differ=$((differ + 1))
else
    same=$((same + 1))
fi

echo "emit_test_run parity: $same identical, $differ divergent"
if [ "$differ" -ne 0 ] || [ "$reject" -ne 0 ]; then
    echo "emit_test_run parity FAILED"
    exit 1
fi
echo "emit_test_run parity OK"
