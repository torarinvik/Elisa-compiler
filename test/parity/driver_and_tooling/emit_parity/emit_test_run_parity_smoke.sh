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
#     agree byte-for-byte, let alone two compilers. Everything else on that path is
#     deterministic and IS compared: the classification line, the replayed
#     `panic at FILE:LINE:COL: MESSAGE`, and the `[ ACTIVE   ]` line the shim writes.
#
#     That the panic TEXT is comparable at all is new. stage1 used to lower `panic` to a
#     bare `abort()`, so a panicking program died silently and there was nothing to
#     replay; the report is now emitted, and this case is what holds it.
#
# The signal name is the part most likely to regress: system() runs the command through
# `/bin/sh -c`, which reports a signalled child as a NORMAL exit with code 128+N. Reading
# the wait status' low byte finds no signal at all and prints ` (exit 134)` where stage0
# prints ` (signal abort trap)`. The panic case below is what catches that.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"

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
    local require_pass=0
    if [[ "${1:-}" == "--require-pass" ]]; then
        require_pass=1
        shift
    fi
    local s0 s1 rc0 rc1 attempt
    # The compiler-backed fixture can reach Stage0's checkpoint boundary.
    # Resume that exact invocation, with a fixed limit for genuine failures.
    for attempt in 1 2 3; do
        s0="$("$ELISACORE_BIN" -emit test "$@" "$src" </dev/null 2>"$WORK/stage0.stderr")"; rc0=$?
        [[ "$require_pass" -eq 1 && "$rc0" -eq 75 ]] || break
        grep -Fq 'analysis checkpoint saved' "$WORK/stage0.stderr" || break
    done
    s1="$(bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$@" "$src" 2>"$WORK/stage1.stderr")"; rc1=$?
    if [[ "$require_pass" -eq 1 ]]; then
        local expected_summary='^\[ SUMMARY +\] 1 test\(s\) selected; passed=1 skipped=0 failed=0$'
        if [[ "$rc0" -ne 0 || "$rc1" -ne 0 ]] || ! grep -Eq "$expected_summary" <<<"$s0" || ! grep -Eq "$expected_summary" <<<"$s1"; then
            differ=$((differ + 1))
            echo "FAIL: $label must pass exactly one test under both compilers (stage0 rc=$rc0, stage1 rc=$rc1)"
            printf '%s\n' "$s0" | tail -6
            printf '%s\n' "$s1" | tail -6
            tail -n 6 "$WORK/stage0.stderr" "$WORK/stage1.stderr" >&2
            return
        fi
    fi
    if [ "$s0" = "$s1" ] && [ "$rc0" = "$rc1" ]; then
        same=$((same + 1))
    else
        differ=$((differ + 1))
        echo "DIFF: $label (stage0 rc=$rc0, stage1 rc=$rc1)"
        diff <(printf '%s\n' "$s0") <(printf '%s\n' "$s1") | head -10
    fi
}

# Compare everything but the backtrace frames, which carry raw addresses. A frame line is
# `    <n>   <image>   0x...  <symbol> + <off>`; collapse each to a marker so their
# PRESENCE and COUNT still have to match while their contents do not.
compare_modulo_backtrace() {
    local label="$1"; local src="$2"; shift 2
    local s0 s1 rc0 rc1
    strip() { sed -E 's/^ +[0-9]+ +[^ ]+ +0x[0-9a-f]+ .*/    <frame>/'; }
    s0="$("$ELISACORE_BIN" -emit test "$@" "$src" </dev/null 2>/dev/null | strip)"; rc0=$?
    s1="$(bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$@" "$src" 2>/dev/null | strip)"; rc1=$?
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

compare "all pass"            "$WORK/pass.elisa"
compare "filter exact"        "$WORK/pass.elisa" -filter checks_one
compare "filter substring"    "$WORK/pass.elisa" -filter checks
compare "filter suffix"       "$WORK/pass.elisa" -filter one
compare "filter no match"     "$WORK/pass.elisa" -filter zzzz
compare "no @test at all"     "$WORK/none.elisa"
compare "skipped"             "$WORK/skip.elisa"
compare "skipped, filtered"   "$WORK/skip.elisa" -filter skipped
# This regression parses compiler ASTs and then traverses them through Semantic. An @test
# must be a plain C-callable entry point while creating its AST store in its own frame.
python3 "$REPO_ROOT/test/proofs/semantic_ownership/borrows_and_aliases/check_readonly_ref_generic_owner_identity.py"
compare "compiler AST store and readonly lookup" "$REPO_ROOT/test/parity/driver_and_tooling/emit_parity/readonly_lookup_smoke.elisa" --require-pass

# The failure path: status lines only (see the header).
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
