# shellcheck shell=bash
# How a check runs the programs that Stage0 makes, where they need more than Stage1's.

# A Stage0 program writes the message of a panic with printf and then calls abort(). With glibc
# the message is lost when the output goes to a file or a pipe, since abort() does not write out
# what a stream still holds. Stage1's programs write it past the streams.
#
# Runs COMMAND, a program that Stage0 made or Stage0 itself with `-emit test`, so that the
# message comes through on every system: stdbuf hands the setting down to child processes.
with_stage0_panic_text() {
  if [[ "$(uname -s)" == Linux ]]; then
    stdbuf -oL "$@"
  else
    "$@"
  fi
}
