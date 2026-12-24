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
