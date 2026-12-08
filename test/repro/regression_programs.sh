# shellcheck shell=bash
# The regression programs of test/repro, for the smokes that sweep all of them (the
# emit_*_parity smokes, llvm_verifier_smoke.sh and opt_pipeline_smoke.sh). Sourcing this file
# fills REGRESSION_PROGRAMS with the path of every .elisa file in the topic folders below this
# one, sorted by path, and defines regression_sweep:
#
#     source "$REPO_ROOT/test/repro/regression_programs.sh"
#     regression_sweep "$REPO_ROOT"/test/fixtures/ast/*.elisa
#     for src in "${SWEEP_PROGRAMS[@]}"; do ...
#
# borrow_and_escape_suites/ is left out: each suite in it belongs to the one smoke that checks
# its accepted and rejected programs, and the sweeps never covered them.
REGRESSION_PROGRAMS=()
while IFS= read -r regression_program; do
    REGRESSION_PROGRAMS+=("$regression_program")
done < <(find "$(dirname -- "${BASH_SOURCE[0]}")" -path '*/borrow_and_escape_suites' -prune \
    -o -name '*.elisa' -print | LC_ALL=C sort)
unset regression_program
source "$(dirname -- "${BASH_SOURCE[0]}")/../parity/shared/gate_runner/gate_shard.sh"

# regression_sweep [EXTRA_PROGRAM...]
#
# Fills SWEEP_PROGRAMS with the regression programs followed by the extra programs, keeping
# only this run's shard of them. The gate splits a long sweep into shards that run as separate
# checks: it sets ELISA_GATE_SHARD to "K/N" (K counts from 1), and shard K keeps every N-th
# program starting at the K-th. Together the N shards cover every program exactly once. With
# ELISA_GATE_SHARD unset the sweep keeps every program. A shard that holds none of them ends
# the calling smoke as a pass (a wide pool can have more shards than a sweep has programs).
regression_sweep() {
    local all_programs=("${REGRESSION_PROGRAMS[@]}" "$@") index
    gate_shard_parse
    SWEEP_PROGRAMS=()
    for index in "${!all_programs[@]}"; do
        (( index % GATE_SHARD_COUNT == GATE_SHARD_NUMBER - 1 )) && SWEEP_PROGRAMS+=("${all_programs[$index]}")
    done
    if (( ${#all_programs[@]} == 0 )); then
        echo "regression_sweep: there are no programs to sweep" >&2
        exit 2
    fi
    (( ${#SWEEP_PROGRAMS[@]} == 0 )) && gate_shard_nothing_to_do "regression sweep" "${#all_programs[@]}"
    if (( GATE_SHARD_COUNT > 1 )); then
        echo "regression sweep: shard $GATE_SHARD_NUMBER/$GATE_SHARD_COUNT, ${#SWEEP_PROGRAMS[@]} of ${#all_programs[@]} programs"
    fi
}
