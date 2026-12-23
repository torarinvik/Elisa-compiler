#!/usr/bin/env bash
# `-emit test -test-source PATH` runs only the `@test` functions declared in PATH, which
# must be the source file or a file it includes. A package manager compiles a package
# with its dependencies in one unit and passes the package's own files, so the
# dependencies' tests do not run.
#
# Every case runs on both compilers.
#
# The unit: root.elisa includes one/first.elisa and two/second.elisa, each declaring one
# test. Second's panics, so running it by mistake fails the run. The tests are top-level
# and differently named: two top-level tests with one name collide, and neither compiler
# can run a `@test` declared inside a module yet.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/stage0_programs.sh"

WORK="$(mktemp -d)" || exit 1
WORK="$(cd -- "$WORK" && pwd -P)" || exit 1
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$WORK/one" "$WORK/two" "$WORK/elsewhere"
cat > "$WORK/root.elisa" <<'PROGRAM'
include "./one/first.elisa"
include "./two/second.elisa"

@test
def at_the_root() -> void:
    return
PROGRAM
cat > "$WORK/one/first.elisa" <<'PROGRAM'
@test
def from_first() -> void:
    return
PROGRAM
cat > "$WORK/two/second.elisa" <<'PROGRAM'
@test
def from_second() -> void can[Abort.Panic]:
    panic("the second file's test ran")
PROGRAM
cp "$WORK/one/first.elisa" "$WORK/elsewhere/first.elisa"
ln -s "$WORK/one" "$WORK/linked"

# Run -emit test on root.elisa with $COMPILER and the given options; the report goes to
# $WORK/report.
run_tests() {
    if [[ "$COMPILER" == stage0 ]]; then
        ELISACORE_RETAINED_SERVER= with_stage0_panic_text "$ELISACORE_BIN" -emit test "$@" "$WORK/root.elisa" >"$WORK/report" 2>"$WORK/stderr"
    else
        bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$@" "$WORK/root.elisa" >"$WORK/report" 2>"$WORK/stderr"
    fi
    status=$?
}

# Whether the last run passed with exactly $1 tests selected.
passed() {
    [[ "$status" -eq 0 ]] && grep -Eq "^\[ SUMMARY +\] $1 test\(s\) selected; passed=$1 skipped=0 failed=0$" "$WORK/report"
}

for COMPILER in stage0 stage1; do
    run_tests -test-source "$WORK/one/first.elisa"
    passed 1 || { fail "$COMPILER: one file selects its one test (status $status)"; tail -n 5 "$WORK/report" "$WORK/stderr"; }

    run_tests -test-source "$WORK/two/../one/first.elisa"
    passed 1 || fail "$COMPILER: a path with .. names the same file (status $status)"

    run_tests -test-source "$WORK/linked/first.elisa"
    passed 1 || fail "$COMPILER: a path through a symbolic link names the same file (status $status)"

    run_tests -test-source "$WORK/one/first.elisa" -test-source "$WORK/root.elisa"
    passed 2 || fail "$COMPILER: the option repeats (status $status)"

    run_tests -test-source "$WORK/two/second.elisa"
    [[ "$status" -ne 0 ]] && grep -q "the second file's test ran" "$WORK/report" || fail "$COMPILER: the second file's test is the one that runs (status $status)"

    run_tests
    [[ "$status" -ne 0 ]] && grep -Eq "3 test\(s\) selected" "$WORK/report" || fail "$COMPILER: without the option every test runs (status $status)"

    run_tests -test-source "$WORK/one/missing.elisa"
    if [[ "$status" -eq 0 ]] || ! grep -q "error: -test-source .*missing.elisa: not the source file or a file it includes" "$WORK/stderr"; then
        fail "$COMPILER: a path that does not exist is an error (status $status)"
        tail -n 3 "$WORK/stderr"
    fi

    run_tests -test-source "$WORK/elsewhere/first.elisa"
    grep -q "not the source file or a file it includes" "$WORK/stderr" || fail "$COMPILER: a file the unit does not include is an error (status $status)"
done

if [[ "$failures" -ne 0 ]]; then
    echo "emit_test_source_smoke: $failures failure(s)"
    exit 1
fi
echo "emit_test_source_smoke: ok"
