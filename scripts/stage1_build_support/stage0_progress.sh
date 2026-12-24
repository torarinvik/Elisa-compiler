# shellcheck shell=bash
# How far a Stage0 run came that saved its analysis and ended with status 75, to be started again.
# Stage0 stops itself after about half a minute. On a loaded machine reading the saved analysis back
# takes that long, so every run would save the same state once more. A caller that sees a run come
# no further than the one before it sets ELISACORE_ANALYSIS_BOOTSTRAP=0, and Stage0 runs to its end.

# The checked declarations and final phases of the last checkpoint that LOG names, as two numbers.
stage0_progress() {
  sed -nE 's#.*checkpoint saved \(([0-9]+)/[0-9]+ declarations, ([0-9]+)/[0-9]+ .*#\1 \2#p' "$1" | tail -n 1
}

# Whether the run that reached AFTER came further than the one that reached BEFORE. Without both it
# counts as further, since nothing shows that it stands still.
stage0_got_further() {
  [[ -n "$1" && -n "$2" ]] || return 0
  local before_declarations before_phases after_declarations after_phases
  read -r before_declarations before_phases <<< "$1"
  read -r after_declarations after_phases <<< "$2"
  ((after_declarations > before_declarations || (after_declarations == before_declarations && after_phases > before_phases)))
}

# Run a seed to its end: seed_until_complete GUARD_SECONDS EXPECTED_SECONDS ARGUMENTS...
# Stage0 may save its analysis and stop (status 75); the seed is then started again and goes on from
# there. A run is never stopped for being slow, because Stage0 saves nothing when it is killed and the
# work would be lost: only the guard, which all runs share, ends a seed (status 124). The caller defines
# seed_within and names in ELISA_STAGE1_SEED_PROGRESS the file where a run leaves how far it came.
seed_until_complete() {
  local guard="$1" expected="$2" started="$SECONDS" status=75 remaining reached="" progress
  shift 2
  while [[ "$status" == 75 ]]; do
    remaining=$((guard - (SECONDS - started)))
    if ((remaining <= 0)); then
      echo "seed: the seed did not finish within ${guard}s" >&2
      return 124
    fi
    : > "$ELISA_STAGE1_SEED_PROGRESS"
    status=0
    seed_within "$remaining" "$expected" "$@" || status=$?
    # The first run has said that the seed is slow.
    expected="$guard"
    [[ "$status" == 75 ]] || break
    progress="$(<"$ELISA_STAGE1_SEED_PROGRESS")"
    if stage0_got_further "$reached" "$progress"; then
      echo "seed: resuming the seed from its saved checkpoint" >&2
    else
      echo "seed: Stage0 stopped where it had stopped before; the next run goes on to the end" >&2
      export ELISACORE_ANALYSIS_BOOTSTRAP=0
    fi
    reached="${progress:-$reached}"
  done
  return "$status"
}
