# shellcheck shell=bash
# How a check states what must hold. Source this file after `set -e`.

# The status a shell reports for a program that LLVM's trap ended, as a failed bounds or overflow
# check does. The instruction is ud2 on x86-64, which raises SIGILL, and brk on ARM, which raises
# SIGTRAP; the status is 128 and the signal's number.
case "$(uname -m)" in
  x86_64 | amd64) ELISA_TRAP_STATUS=132 ;;
  *) ELISA_TRAP_STATUS=133 ;;
esac

# Neither of these two lines ends a check that runs under `set -e`:
#
#   [[ "$result" -eq 42 ]]
#   ! grep -q unwanted "$output"
#
# bash 3.2, with which macOS runs the checks, goes on after a failed [[ ]] or (( )) that stands
# alone, and every bash goes on after a command whose result `!` inverts. Write
#
#   [[ "$result" -eq 42 ]] || failed_here
#   must_fail grep -q unwanted "$output"
#
# test/parity/gate_qualification/bare_assertions_smoke.sh finds lines of the first kind.

# Ends the check and shows the line that called it.
failed_here() {
  stop_check_at "${BASH_SOURCE[1]}" "${BASH_LINENO[0]}" 'this does not hold'
}

# Runs COMMAND and ends the check unless the command answers no. One that could not run has
# given no answer, and neither has a search or a comparison that could not read its files:
# grep, rg, cmp and diff say 1 for no and more for trouble.
must_fail() {
  local status=0 answered=1
  "$@" || status=$?
  case "${1##*/}:$status" in
    *:126 | *:127) answered=0 ;;
    grep:[01] | rg:[01] | cmp:[01] | diff:[01]) ;;
    grep:* | rg:* | cmp:* | diff:*) answered=0 ;;
  esac
  if [[ "$status" -eq 0 ]]; then
    stop_check_at "${BASH_SOURCE[1]}" "${BASH_LINENO[0]}" 'this must fail and does not'
  elif [[ "$answered" -eq 0 ]]; then
    stop_check_at "${BASH_SOURCE[1]}" "${BASH_LINENO[0]}" "this could not run (status $status)"
  fi
}

# stop_check_at FILE LINE REASON
stop_check_at() {
  echo "${1##*/}:$2: $3: $(sed -n "${2}s/^ *//p" "$1" 2>/dev/null || true)" >&2
  exit 1
}
