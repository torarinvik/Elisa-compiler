#!/usr/bin/env bash
# Run stage1 gates on a remote Linux host against commits, or a snapshot of a checkout.
#
#   tools/remote/remote_gate.sh --host linux-gate [options] <s1-rev> <gate|alias|suite>...
#   tools/remote/remote_gate.sh --host linux-gate --attach <run-id>      # re-attach after a drop
#
# Options:
#   --s1-repo PATH   repo/worktree holding <s1-rev> (default: this repo)
#   --s0-repo PATH   stage0 repo (default: "$HOME/Documents/Coding Projects/Go projects/Elisa-core")
#   --s0-rev REV     stage0 revision (default: main of --s0-repo)
#   --seed fast      build the compiler under test at -O2, each object emission process
#                    optimising its own functions (the default): minutes faster to build,
#                    slightly slower to run
#   --seed release   optimise the whole module at --opt, as a release does; gate a fold
#                    into the mains with this seed
#   --opt -O0..-O3   opt level of a release seed (default -O3, the repo default)
#   --jobs N         total job cap (default: the host's cpu-cap column in hosts.local)
#
# Aliases: gen3=self_host_gen3_smoke diag=diagnostics_smoke internal=semantic_internal_diff
#          escape=adversarial_escape_smoke backend=backend_native_smoke; any other name is the
#          script <name>.sh below test/parity.
# Suites run the whole parity gate, test/parity/run_all.sh, with the host's share of cores:
#          full, quick, profile:NAME, or only:GLOB,GLOB... (the checks whose names match;
#          a `?` stands for a space inside a named check's name).
#
# A revision of WORKTREE (for <s1-rev> or --s0-rev) ships that checkout as it is on disk,
# uncommitted edits and untracked files included, ignored files not: a snapshot commit is made
# in a private index without touching the checkout's branch, index or files, and the verdict
# names that commit. The same edits on the same parent give the same commit, so the host
# reuses its Stage0 build and seed.
#
# What happens: both trees go over with `git archive` (worktrees share the object db, so any
# commit in either repo works; uncommitted edits travel only as a WORKTREE snapshot). On the host
# (/root/elisa only; the box may be shared): stage0 is built once per rev, stage1 is seeded
# once per (s1 rev, s0 rev, seed), then every gate runs IN PARALLEL in its own copy of the
# seeded tree. Output: a per-gate summary; rows the host cannot honour (host_invalid.txt) are
# reported SKIP-HOST, not FAIL. Logs stay in /root/elisa/runs/<run-id>/ on the host and are
# copied to build/remote-runs/<run-id>/ here while attached.
#
# Each suite is then compared with the baseline of that suite on that host,
# build/remote-runs/baselines/<host>-<suite>, by test/parity/shared/gate_runner/gate_compare.sh:
# a check that passed there and fails now is a NEW failure, and a check that was already
# failing shows the failure lines it gained. The first run of a suite on a host records the
# baseline; ELISA_REMOTE_ACCEPT=1 makes a run's results the new baseline. When suites ran, the
# exit status is that comparison's: 1 for any new failure, else 0, even if checks that were
# already failing still fail.
set -euo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/hosts.sh"
HOST=""; S1_REPO="$(cd "$HERE/../.." && pwd)"
S0_REPO="$HOME/Documents/Coding Projects/Go projects/Elisa-core"; S0_REV=main; OPT=-O3; SEED=fast; JOBS=0; ATTACH=""
args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="$2"; shift 2 ;;
    --s1-repo) S1_REPO="$2"; shift 2 ;;
    --s0-repo) S0_REPO="$2"; shift 2 ;;
    --s0-rev) S0_REV="$2"; shift 2 ;;
    --opt) OPT="$2"; shift 2 ;;
    --seed) SEED="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --attach) ATTACH="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 0 ;;
    *) args+=("$1"); shift ;;
  esac
done
[[ "$SEED" == fast || "$SEED" == release ]] || { echo "remote_gate: --seed must be fast or release" >&2; exit 2; }
[[ -n "$HOST" ]] || { echo "remote_gate: --host required (aliases: $(host_aliases | tr '\n' ' '))" >&2; exit 2; }
host_ssh_args "$HOST"
[[ "$JOBS" -gt 0 ]] 2>/dev/null || JOBS=$HOST_CPU_CAP
W=/root/elisa
# A host can vanish mid-run and take its logs with it. While attached, copy the run's logs,
# rc files and each gate's build/gate-failures, gate-timings.tsv and gate-memory.tsv to
# build/remote-runs/<run-id>/ in this checkout, every ELISA_REMOTE_MIRROR_SECS (default 60)
# and once more when the run ends.
MIRROR_ROOT="$(cd "$HERE/../.." && pwd)/build/remote-runs"
mirror() {  # run-id
  mkdir -p "$MIRROR_ROOT/$1"
  rssh "cd $W/runs/$1 && tar -cf - \$(ls -d out rc *.log *.rc *.secs */build/gate-failures */build/gate-*.tsv 2>/dev/null)" |
    tar -xf - -C "$MIRROR_ROOT/$1" 2>/dev/null || true
}
# A rented host's SSH proxy sometimes drops a connection while the run carries on in its own
# session. follow() then connects again and shows the run's output from the first line it
# has not shown yet. It stops once the run has exited, or when the host has stayed
# unreachable for ELISA_REMOTE_RECONNECT_SECS (default 900).
follow() {  # run-id: block (no polling) until the detached run exits, mirroring as it goes
  ( while sleep "${ELISA_REMOTE_MIRROR_SECS:-60}"; do mirror "$1"; done ) & local mirror_pid=$!
  local shown="$MIRROR_ROOT/$1/followed" reachable_at=$SECONDS started status
  mkdir -p "$MIRROR_ROOT/$1"
  : > "$shown"
  while :; do
    started=$SECONDS
    # gate_body writes the pid file itself; wait for it rather than race it.
    status=0
    rssh "for i in \$(seq 50); do [ -s $W/runs/$1/pid ] && break; sleep 0.2; done; tail -n +$(( $(wc -l < "$shown") + 1 )) --pid=\$(cat $W/runs/$1/pid) -f $W/runs/$1/out" |
      tee -a "$shown" || status=${PIPESTATUS[0]}
    # Any status but ssh's own 255 means tail ended because the run did.
    [[ "$status" -ne 255 ]] && break
    (( SECONDS - started > 30 )) && reachable_at=$SECONDS
    if (( SECONDS - reachable_at > ${ELISA_REMOTE_RECONNECT_SECS:-900} )); then
      echo "remote_gate: $HOST unreachable for ${ELISA_REMOTE_RECONNECT_SECS:-900}s; re-attach with --attach $1" >&2
      break
    fi
    sleep 15  # poll-ok: a pause before reconnecting to a host that dropped us, not a status poll
  done
  kill "$mirror_pid" 2>/dev/null || true; wait "$mirror_pid" 2>/dev/null || true
  mirror "$1"
  echo "remote_gate: logs copied to $MIRROR_ROOT/$1"
}
# compare_suites RUN-ID: compares each suite of the run with its baseline; prints `none` when
# the run had no suite, else succeeds only when no suite gained a failure.
compare_suites() {
  local log label work status=0 found=0
  for log in "$MIRROR_ROOT/$1"/suite_*.log; do
    [[ -f "$log" ]] || continue
    found=1
    label="$(basename "$log" .log)"
    # The suite's first line names the work tree its logs refer to.
    work="$(sed -n -E 's/^suite .* checks at a time in (.*)$/\1/p' "$log" | head -1)"
    bash "$HERE/../../test/parity/shared/gate_runner/gate_compare.sh" \
      "$MIRROR_ROOT/baselines/$HOST-$label" "$log" "$MIRROR_ROOT/$1/$label/build/gate-failures" \
      "${work:-$W/work}" ${ELISA_REMOTE_ACCEPT:+--accept} || status=1
  done
  (( found )) || echo none
  return "$status"
}
# finish_run RUN-ID: the run's exit status, by the comparison when it ran suites.
finish_run() {
  local rc compared status=0
  rc=$(rssh "cat $W/runs/$1/rc 2>/dev/null || echo 3" | tail -1)
  echo "remote_gate: total $(( $(date +%s) - t0 ))s rc=$rc (logs: $HOST:$W/runs/$1/)"
  compared="$(compare_suites "$1")" || status=1
  printf '%s\n' "$compared" | grep -vx none || true
  if [[ "$compared" == none || "$rc" == 2 || "$rc" == 3 ]]; then exit "$rc"; fi
  exit "$status"
}
t0=$(date +%s)
if [[ -n "$ATTACH" ]]; then
  follow "$ATTACH"
  finish_run "$ATTACH"
fi
[[ ${#args[@]} -ge 2 ]] || { echo "usage: remote_gate.sh --host H <s1-rev> <gate>..." >&2; exit 2; }
# A commit holding REPO's working tree, built in a private copy of its index. It takes the
# parent's dates, so the same edits on the same parent always give the same commit.
snapshot_commit() {  # repo
  local repo="$1" parent index tree date
  parent="$(git -C "$repo" rev-parse --verify HEAD)"
  index="$(mktemp)"
  cp "$(git -C "$repo" rev-parse --path-format=absolute --git-path index)" "$index"
  GIT_INDEX_FILE="$index" git -C "$repo" add -A
  tree="$(GIT_INDEX_FILE="$index" git -C "$repo" write-tree)"
  rm -f "$index"
  if [[ "$tree" == "$(git -C "$repo" rev-parse "$parent^{tree}")" ]]; then
    printf '%s\n' "$parent"
    return 0
  fi
  date="$(git -C "$repo" log -1 --format=%cI "$parent")"
  GIT_AUTHOR_DATE="$date" GIT_COMMITTER_DATE="$date" \
    git -C "$repo" commit-tree "$tree" -p "$parent" -m "Working tree of $(basename "$repo") for a remote gate"
}
resolve_revision() {  # repo rev
  if [[ "$2" == WORKTREE ]]; then snapshot_commit "$1"; else git -C "$1" rev-parse --verify "$2^{commit}"; fi
}
S1_REV="$(resolve_revision "$S1_REPO" "${args[0]}")"
S0_REV="$(resolve_revision "$S0_REPO" "$S0_REV")"
GATES=()
for g in "${args[@]:1}"; do
  case "$g" in
    gen3) GATES+=(self_host_gen3_smoke) ;; diag) GATES+=(diagnostics_smoke) ;;
    internal) GATES+=(semantic_internal_diff) ;; escape) GATES+=(adversarial_escape_smoke) ;;
    backend) GATES+=(backend_native_smoke) ;;
    full|quick) GATES+=("suite:$g") ;; profile:*) GATES+=("suite:${g#profile:}") ;;
    only:*) GATES+=("suite:$g") ;; *) GATES+=("$g") ;;
  esac
done
s1=${S1_REV:0:12}; s0=${S0_REV:0:12}
RUN="$(date +%Y%m%d-%H%M%S)-$s1-$$"
R="$W/runs/$RUN"
echo "remote_gate: host=$HOST s1=$s1 s0=$s0 seed=$SEED opt=$OPT gates=${GATES[*]} run=$RUN"
t0=$(date +%s)
# Concurrent runs from several agents share the host: a tree is unpacked into a private
# .part.<run> dir and published by rename under a per-tree flock, so a reader never sees a
# half-written tree and two shippers of one rev never interleave.
# An archive has no .git, so each tree gets a SNAPSHOT naming its commit, which the
# provenance scripts read in place of `git rev-parse`.
# A tree travels as the difference from the last tree of its kind (s0 or s1) sent to the host,
# kept in $W/src/<kind>-base: rsync compares contents and sends only the changed parts, so a
# one-file edit costs kilobytes, not the whole archive. The base is updated and copied to the
# revision's own directory under one host lock, which the remote rsync also holds.
ship() {  # repo rev dir
  if rssh "test -f $3/.shipped"; then return 0; fi
  local commit kind stage
  commit="$(git -C "$1" rev-parse "$2^{commit}")"
  kind="$(basename "$3")"; kind="${kind%%-*}"
  stage="$(mktemp -d)"
  git -C "$1" archive --format=tar "$2" | tar -x -C "$stage"
  echo "source_revision: $commit" > "$stage/SNAPSHOT"
  rssh "mkdir -p $W/locks $W/src/$kind-base"
  # A dropped connection loses only the transfer: the next attempt sends what is still missing.
  local attempt
  for attempt in 1 2 3; do
    rsync -a --delete --checksum --compress \
      -e "ssh ${SSH_ARGS[*]:0:${#SSH_ARGS[@]}-1}" \
      --rsync-path="flock $W/locks/ship-$kind.lock rsync" \
      "$stage/" "${SSH_ARGS[${#SSH_ARGS[@]}-1]}:$W/src/$kind-base/" && break
    if (( attempt == 3 )); then
      echo "remote_gate: could not send the $kind tree to $HOST" >&2
      rm -rf "$stage"
      return 1
    fi
    sleep 15  # poll-ok: a pause before retrying a transfer the host dropped, not a status poll
  done
  rm -rf "$stage"
  rssh "exec 9>$W/locks/ship-$kind.lock && flock 9 &&
    if [ ! -f $3/.shipped ]; then
      rm -rf $3.part.$RUN && cp -a $W/src/$kind-base $3.part.$RUN && touch $3.part.$RUN/.shipped &&
      rm -rf $3 && mv $3.part.$RUN $3; fi"
}
ship "$S0_REPO" "$S0_REV" "$W/src/s0-$s0" & p0=$!
ship "$S1_REPO" "$S1_REV" "$W/src/s1-$s1" & p1=$!
wait $p0; wait $p1
# The remote half, host-invalid list and shim travel from THIS checkout into the RUN dir:
# bash reads a script lazily, so overwriting a shared copy under a running gate corrupts it
# (seen: "syntax error near unexpected token fi" in a concurrent run).
rssh "mkdir -p $R $W/bin && cat > $R/gate_body.sh" < "$HERE/gate_body.sh"
rssh "cat > $R/compiler_rebuild_timeout.sh" < "$HERE/../../test/parity/shared/compiler_rebuild_timeout.sh"
rssh "cat > $R/compiler_rebuild_timeout.py" < "$HERE/../../test/parity/shared/compiler_rebuild_timeout.py"
rssh "cat > $R/host_invalid.txt" < "$HERE/host_invalid.txt"
rssh "cat > $R/clang_shim && chmod 755 $R/clang_shim && cp $R/clang_shim $W/bin/.clang.$RUN && mv -f $W/bin/.clang.$RUN $W/bin/clang && for n in clang++ cc; do [ -e $W/bin/\$n ] || ln -s clang $W/bin/\$n; done" < "$HERE/clang_shim"
echo "ship: $(( $(date +%s) - t0 ))s"
# Quoted for the host's shell: a suite's globs must reach gate_body.sh unexpanded.
# The run is niced, so the host's sshd still answers while the gate keeps every core busy:
# an overloaded host otherwise times out during the SSH handshake and cannot be reached.
rssh "cd $R && ELISA_REMOTE_SEED=$SEED nohup setsid -f nice -n 10 bash $R/gate_body.sh $s1 $s0 $OPT $JOBS $(printf '%q ' "${GATES[@]}") > out 2>&1 < /dev/null"
# A dropped connection loses nothing on a live host: re-attach with --attach $RUN.
follow "$RUN"
finish_run "$RUN"
