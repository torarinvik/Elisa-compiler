# shellcheck shell=bash
# The regression programs of test/repro, for the smokes that sweep all of them (the
# emit_*_parity smokes, llvm_verifier_smoke.sh and opt_pipeline_smoke.sh). Sourcing this file
# fills REGRESSION_PROGRAMS with the path of every .elisa file in the topic folders below this
# one, sorted by path:
#
#     source "$REPO_ROOT/test/repro/regression_programs.sh"
#     for src in "${REGRESSION_PROGRAMS[@]}"; do ...
#
# borrow_and_escape_suites/ is left out: each suite in it belongs to the one smoke that checks
# its accepted and rejected programs, and the sweeps never covered them.
REGRESSION_PROGRAMS=()
while IFS= read -r regression_program; do
    REGRESSION_PROGRAMS+=("$regression_program")
done < <(find "$(dirname -- "${BASH_SOURCE[0]}")" -path '*/borrow_and_escape_suites' -prune \
    -o -name '*.elisa' -print | LC_ALL=C sort)
unset regression_program
