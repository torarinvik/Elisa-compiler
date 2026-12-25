# Fork-free process observation for the RSS guards (sourced by elisac_stage1.sh,
# elisac_stage1_seed.sh via it, and self_host_gen2.sh).
#
# Every guard poll used to be `ps -o rss= -p PID | awk ...` plus an external `sleep` plus an
# awk for the backoff: four fork+execs per poll. Polling every 50 ms, that was ~3.5k
# processes for a two-minute compile and ~16k for the 7-minute self-compile -- ~10% of the
# wall clock and 90% of the minor page faults /usr/bin/time charged to the compile (the
# compiler itself took 310k faults; the guarded run 2.86M). On Linux the same facts are in
# /proc and bash can read them and sleep with builtins, so a poll forks nothing. Everywhere
# else (macOS has no /proc) the original ps/sleep path is kept unchanged.
#
# Results come back in globals, never through $(...), which would fork a subshell.

# The resident memory, in KB, that one Stage1 compile may use unless the caller sets
# another limit. The largest input is the compiler itself: on Linux x86-64 (2026-12-23) its
# build of itself peaks at 14.1 GB when Stage0 built the product and at 16.0 GB when Stage1
# did, and the former 12 GiB stopped both. macOS counts no compressed pages, so the same build
# stayed below that limit on a Mac with 24 GB. 18 GiB (19.3 GB) leave a fifth above the peak.
PROCESS_STAGE1_MAX_RSS_KB=18874368

elisa_rss_have_proc=0
[[ -r /proc/self/status ]] && elisa_rss_have_proc=1
elisa_rss_sleep_fd=""

# PROCESS_RSS_KB <- resident set of $1 in KB, or "" when the process is gone.
# PROCESS_STATE  <- its one-letter state ("Z" for a zombie), or "" when gone.
process_observe() {
  local pid="$1" key value _rest
  PROCESS_RSS_KB=""
  PROCESS_STATE=""
  if (( elisa_rss_have_proc )); then
    [[ -r "/proc/$pid/status" ]] || return 0
    # A zombie has no VmRSS line; State is always present while the entry exists.
    while read -r key value _rest; do
      case "$key" in
        State:) PROCESS_STATE="$value" ;;
        VmRSS:) PROCESS_RSS_KB="$value"; break ;;
      esac
    # The process may end between the test and the opening; the message must go nowhere, so stderr is redirected first.
    done 2>/dev/null <"/proc/$pid/status" || true
    return 0
  fi
  # One snapshot keeps state and RSS consistent if the child exits between
  # observations and avoids an extra ps and awk on each macOS poll.
  read -r PROCESS_STATE PROCESS_RSS_KB < <(ps -o stat= -o rss= -p "$pid" 2>/dev/null) || true
}

# Sleep $1 seconds (a decimal such as 0.05). On Linux a `read -t` on a pipe nobody writes
# to is a builtin timed wait; the pipe is opened once per shell.
process_sleep() {
  if (( elisa_rss_have_proc )) && (( BASH_VERSINFO[0] >= 4 )); then
    if [[ -z "$elisa_rss_sleep_fd" ]]; then
      # The group keeps the 2>/dev/null to this open: on a bare `exec` it would silence
      # the caller's stderr for the rest of the shell (seed errors vanished that way).
      { exec {elisa_rss_sleep_fd}<> <(:); } 2>/dev/null || elisa_rss_sleep_fd="none"
    fi
    if [[ "$elisa_rss_sleep_fd" != "none" ]]; then
      read -r -t "$1" -u "$elisa_rss_sleep_fd" _ 2>/dev/null || true
      return 0
    fi
  fi
  sleep "$1"
}

# Seconds (decimal string) -> integer microseconds, without awk. Unparseable input gives
# the 50 ms default the guards document.
process_seconds_to_us() {
  local s="$1" whole frac
  PROCESS_US=50000
  [[ "$s" =~ ^([0-9]*)(\.([0-9]*))?$ ]] || return 0
  whole="${BASH_REMATCH[1]:-0}"
  frac="${BASH_REMATCH[3]:-}000000"
  frac="${frac:0:6}"
  PROCESS_US=$(( 10#$whole * 1000000 + 10#$frac ))
}

# Microseconds -> "S.UUUUUU" for sleep/read -t.
process_us_to_seconds() {
  printf -v PROCESS_SECONDS '%d.%06d' $(( $1 / 1000000 )) $(( $1 % 1000000 ))
}
