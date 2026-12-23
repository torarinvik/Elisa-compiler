# shellcheck shell=bash
# How a check links and runs the programs that Stage0 makes, where they need more than Stage1's.

# Stage0's code for a module which includes the runtime's source defines the runtime twice at the
# link: in the module's object, and in the runtime object that it is linked with or that lies
# beside it in Stage0's archive. The link needs the second for a few functions. The first
# definition is meant. macOS's linker takes it when it strips dead code, with a warning; the
# linkers for ELF need to be told.
ELISA_STAGE0_ARCHIVE_FLAGS=""
[[ "$(uname -s)" != Linux ]] || ELISA_STAGE0_ARCHIVE_FLAGS="-Wl,--allow-multiple-definition"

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

# run_program_of STAGE SECONDS PROGRAM...: elisa_run_timeout (run_timeout.sh) for a program that
# STAGE made, stage0 or stage1. Stage1's run as they are, so that a message they lose is missed.
run_program_of() {
  local stage="$1" seconds="$2"
  shift 2
  if [[ "$stage" == stage0 && "$(uname -s)" == Linux ]]; then
    elisa_run_timeout "$seconds" stdbuf -oL "$@"
  else
    elisa_run_timeout "$seconds" "$@"
  fi
}
