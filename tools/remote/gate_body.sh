#!/usr/bin/env bash
# Remote half of tools/remote/remote_gate.sh. Runs DETACHED on the gate host in
# /root/elisa/runs/<run-id>/:   gate_body.sh <s1> <s0> <opt> <jobs|0> <gate>...
# Writes out (the live log the Mac tails), rc, and <label>.log per gate, where <label> is the
# gate's name with every character outside [A-Za-z0-9_.-] turned into `_`.
# A gate named suite:PROFILE runs the whole parity gate, test/parity/run_all.sh, under that
# profile (full, quick, only:GLOB,GLOB...); see run_suite below.
set -uo pipefail
s1="$1"; s0="$2"; OPT="$3"; JOBS="$4"; shift 4; GATES=("$@")
W="${ELISA_REMOTE_ROOT:-/root/elisa}"; RUNDIR="$PWD"
# Use the exact LLVM selected by setup_host.sh for every tool and CGo flag.
LLVM_CONFIG="${ELISA_REMOTE_LLVM_CONFIG:-$W/bin/llvm-config}"
[[ -x "$LLVM_CONFIG" ]] || { echo "missing selected llvm-config: $LLVM_CONFIG"; exit 2; }
LLVM_BIN_DIR="$("$LLVM_CONFIG" --bindir)"
LLVM_INCLUDE_DIR="$("$LLVM_CONFIG" --includedir)"
LLVM_LIB_DIR="$("$LLVM_CONFIG" --libdir)"
LLVM_VERSION="$("$LLVM_CONFIG" --version)"
LLVM_KEY="${LLVM_VERSION//[^[:alnum:]._-]/_}"
# Our toolchain only; the box is shared (another session's clang-19 stays the default).
export PATH="$W/bin:$W/go/bin:$LLVM_BIN_DIR:/usr/bin:/bin:/usr/sbin:/sbin"
export HOME="$W/home" GOCACHE="$W/cache/go-build" GOPATH="$W/cache/gopath"
# Stage0 is built by its own provenance recipe, which refuses GOFLAGS and records the cgo flags
# in the receipt it writes beside the binary. Every freshness check on this host sees the same
# flags, so the receipt stays valid for the seed and for every gate.
# cgo builds with the host's default C and C++ compilers (GCC here, clang on the Mac): the
# compiler must build with both.
unset GOFLAGS
export CGO_CFLAGS="-I$LLVM_INCLUDE_DIR" CGO_LDFLAGS="-L$LLVM_LIB_DIR -Wl,-rpath,$LLVM_LIB_DIR"
export XDG_CACHE_HOME="$W/cache" ELISA_S0_CACHE_DIR="$W/cache/s0cache"
export ELISA_REMOTE_ROOT="$W" ELISA_REMOTE_LLVM_CONFIG="$LLVM_CONFIG" LLVM_CONFIG
export ELISA_LLVM_BIN_DIR="$LLVM_BIN_DIR"
export ELISA_CLANG="$W/bin/clang" ELISA_REAL_CLANG="$LLVM_BIN_DIR/clang"
export LLC="$LLVM_BIN_DIR/llc" LLVM_MC="$LLVM_BIN_DIR/llvm-mc" ELISA_LLVM_OPT="$LLVM_BIN_DIR/opt"
export ELISA_HOST_LINUX=1 ELISA_HOST_X86_64=1 ELISA_TOOL_SHIM_DIR="$W/bin"
ulimit -s unlimited
mkdir -p "$HOME" "$W/cache" "$W/locks" "$W/seed"
echo $$ > "$RUNDIR/pid"
# Held (shared) for the whole run: the fuzzer pauses while any run holds it.
exec 7>"$W/locks/active.lock"; flock -s 7
finish() { echo "$1" > "$RUNDIR/rc"; exit "$1"; }
# Gate <name> is the script <name>.sh below test/parity of a tree: in an area folder since the
# parity suite was split by compiler area, directly in test/parity in older revisions.
gate_script() { find "$1/test/parity" -type f -name "$2.sh" -print -quit; }
stamp() { date +%s; }
gate_label() { printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_'; }
[[ "$(z3 --version 2>/dev/null)" == *"version 5."* ]] || { echo "z3 >= 5 missing from $W/bin (run setup_host.sh)"; finish 2; }

# --- stage0, once per rev ---------------------------------------------------------------
# Built by compiler/scripts/stage0_provenance.py, the recipe `make build` and the parity gate
# use: it stamps the analysis-cache keys into the binary and writes the receipt the gate's
# freshness guard (scripts/assert_stage0_fresh.sh) verifies against these sources.
S0="$W/src/s0-$s0"; S0BIN="$W/cache/stage0/$s0-$LLVM_KEY-recipe/elisac"
export ELISA_STAGE0_SOURCE_ROOT="$S0/compiler"
S0LOCK="$W/locks/s0-$s0-$LLVM_KEY.lock"
t=$(stamp)
(
  flock 9
  if [[ ! -x "$S0BIN" ]]; then
    mkdir -p "$(dirname "$S0BIN")"
    # A revision new to this host is a first build, not a rebuild: with a cold Go cache it
    # takes minutes, so it runs without the 5-second rebuild limit.
    cd "$S0/compiler" && python3 scripts/stage0_provenance.py build --root . --binary "$S0BIN"
  fi
) 9>"$S0LOCK" > "$RUNDIR/stage0_build.log" 2>&1
[[ -x "$S0BIN" ]] || { echo "stage0 build FAILED:"; tail -20 "$RUNDIR/stage0_build.log"; finish 2; }
echo "stage0 $s0: $(( $(stamp) - t ))s"

# --- stage1 seed, once per (s1, s0, opt) --------------------------------------------------
# A seed from Stage0 analyses the whole compiler on one core, leaving a many-core host idle
# for many minutes. Once the host holds a product seeded for the same LLVM and opt level, a
# new revision is built with that product instead, as `elisac_stage1.sh --rebuild` does on a
# workstation: its object emission runs on ELISA_STAGE1_JOBS processes. Which Stage0 built
# that product does not matter: the bootstrap only compiles the Stage1 sources, and Stage0's
# part in the gate is the oracle, which is always the revision under test. Every product is
# installed under $W/stage1-snapshots/<seed key> while fresh, so a later build can name it as
# its bootstrap; snapshots are kept, since a product checks that its bootstrap still exists
# unchanged. ELISA_REMOTE_SEED_FROM_STAGE0=1 seeds from Stage0 regardless.
# ELISA_REMOTE_SEED=fast (remote_gate.sh --seed fast, the default) builds at -O2 with each
# object emission process optimising its own functions, as a workstation rebuild does: the
# seed takes a fraction of the time, and the compiler under test runs slightly slower.
# ELISA_REMOTE_SEED=release optimises the whole module at $OPT, as a release does.
case "${ELISA_REMOTE_SEED:-fast}" in
  fast) SEED_OPT=-O2; SEED_PARTITIONED=1; SEED_SUFFIX=-partitioned ;;
  release) SEED_OPT="$OPT"; SEED_PARTITIONED=0; SEED_SUFFIX="" ;;
  *) echo "gate_body: ELISA_REMOTE_SEED must be fast or release"; exit 2 ;;
esac
KEY="$s1-$s0-llvm-$LLVM_KEY$SEED_OPT$SEED_SUFFIX"; SEED="$W/seed/$KEY"; SNAPSHOTS="$W/stage1-snapshots"
t=$(stamp)
(
  flock 9
  if [[ ! -f "$SEED/.seeded" ]]; then
    rm -rf "$SEED" && cp -a "$W/src/s1-$s1" "$SEED" && cd "$SEED" || exit 1
    export REPO_ROOT="$SEED" ELISA_CORE="$S0" ELISACORE_BIN="$S0BIN" \
      ELISA_STAGE1_BIN="$SEED/bin/elisac-stage1" ELISA_RUNTIME_OBJ="$SEED/build/runtime/elisacore_runtime.o" \
      ELISA_STAGE1_SEED_OPT_LEVEL="$SEED_OPT" ELISA_STAGE1_PARTITION_OPTIMIZE="$SEED_PARTITIONED" \
      ELISA_STAGE1_GLOBAL_SEED_LOCK_DIR="$W/locks/seed-global-$KEY" \
      TMPDIR="$SEED/build/tmp" ELISA_STAGE1_SEED_MAX_RSS_KB="${ELISA_STAGE1_SEED_MAX_RSS_KB:-33554432}"
    # Linux seeds can exceed the Mac-sized 4 GB guard. Configure this limit for
    # the verified host's available memory; the remote default is 32 GB.
    mkdir -p bin build/runtime build/tmp
    # A seed of a fresh tree is a first build too, so it runs without the 5-second limit.
    # It stops at each checkpoint Stage0 saves (status 75, every few seconds of analysis);
    # running it again resumes from there. Resume until it finishes, as elisac_stage1.sh does,
    # within ELISA_REMOTE_SEED_SECONDS (default three hours).
    export ELISA_STAGE1_SEED_TIMEOUT_WRAPPED=1
    # Any product for this LLVM can build the sources; the newest is the closest to them.
    bootstrap="$(ls -td "$SNAPSHOTS"/*"-llvm-$LLVM_KEY"-O*/stage1/bin/elisac-stage1 2>/dev/null | head -1)"
    if [[ -n "$bootstrap" && "${ELISA_REMOTE_SEED_FROM_STAGE0:-0}" != 1 ]]; then
      runtime="$(dirname "$bootstrap")/../build/runtime/elisacore_runtime.o"
      echo "seed: building with the Stage1 product $bootstrap"
      export ELISACORE_BIN="$bootstrap" ELISA_STAGE1_SEED_BOOTSTRAP_KIND=stage1 \
        ELISA_STAGE1_SEED_RUNTIME_OBJ="$runtime" \
        ELISA_STAGE1_SEED_RUNTIME_SHA256="$(sha256sum "$runtime" | cut -d' ' -f1)" \
        ELISA_STAGE1_JOBS="${ELISA_STAGE1_JOBS:-$(( JOBS > 1 ? JOBS / 2 : 1 ))}"
    fi
    seed_started=$(stamp); attempt=0
    while :; do
      attempt=$((attempt + 1))
      seed_status=0; bash scripts/elisac_stage1.sh --seed || seed_status=$?
      [[ "$seed_status" == 75 ]] || break
      if (( $(stamp) - seed_started > ${ELISA_REMOTE_SEED_SECONDS:-10800} )); then
        echo "seed: still at a checkpoint after $attempt attempts and ${ELISA_REMOTE_SEED_SECONDS:-10800}s"
        break
      fi
      echo "seed attempt $attempt stopped at a checkpoint; resuming"
    done
    [[ "$seed_status" == 0 && -x bin/elisac-stage1 && -f build/runtime/elisacore_runtime.o ]] || exit 1
    mkdir -p "$SNAPSHOTS" && ELISAC_PREFIX="$SNAPSHOTS/$KEY" bash scripts/install_stage1.sh >/dev/null &&
      touch .seeded
  fi
) 9>"$W/locks/seed-$KEY.lock" > "$RUNDIR/seed.log" 2>&1
if [[ ! -f "$SEED/.seeded" ]]; then
  echo "seed $KEY: FAILED after $(( $(stamp) - t ))s"; grep -v "warning:" "$RUNDIR/seed.log" | tail -25; finish 1
fi
echo "seed $KEY: $(( $(stamp) - t ))s"

# --- gates, in parallel ------------------------------------------------------------------
# cpu.log, every 15 s while the gates run, so a run shows how much of the host it kept busy
# and with what. One line per sample: the seconds since the gates started, the load average,
# the processes running or ready to run and those blocked on I/O, the percentages of CPU time
# spent in programs, in the kernel, idle, waiting for I/O and taken by other guests of the
# host, and the GB of memory available. threads.log, at the same times: the commands with the
# most threads running or ready to run (`count command`), which names what crowds an
# overloaded host. The Mac copies both with the other logs.
(
  started=$(stamp)
  echo "seconds load runnable blocked user% kernel% idle% iowait% stolen% available_GB"
  while [[ ! -f "$RUNDIR/rc" ]]; do
    elapsed=$(( $(stamp) - started ))
    printf '%s %s %s %s\n' "$elapsed" "$(cut -d' ' -f1 /proc/loadavg)" \
      "$(vmstat 1 2 | tail -1 | awk '{print $1, $2, $13, $14, $15, $16, $17}')" \
      "$(awk '/MemAvailable/ {print int($2 / 1048576)}' /proc/meminfo)"
    printf '%s %s\n' "$elapsed" "$(ps -eLo stat=,comm= | awk '$1 ~ /^R/ {count[$2]++} END {for (c in count) print count[c], c}' |
      sort -rn | head -8 | awk '{printf "%s %s, ", $1, $2}')" >> "$RUNDIR/threads.log"
    sleep 13
  done
) > "$RUNDIR/cpu.log" 2>/dev/null &
sampler_pid=$!
# Container quotas can be lower than the visible CPU count and shared by sessions.
# The cap is a hard job count: JOBS = this host's agreed share (hosts.local column 4).
# The gate phase of every run on the host is serialized on one lock, so concurrent runs from
# several agents queue instead of each taking the whole share.
budget=$JOBS; [[ "$budget" -gt 0 ]] 2>/dev/null || budget=8
n=${#GATES[@]}; per=$(( budget / n )); (( per < 2 )) && per=2
slots=$(( budget / per )); (( slots < 1 )) && slots=1
t=$(stamp)
exec 8>"$W/locks/gate-phase.lock"; flock 8
echo "dispatch: $n gates, cap=$budget: $slots at a time x $per jobs (queued $(( $(stamp) - t ))s)"
run_gate() {
  local g="$1" label; label="$(gate_label "$1")"
  if [[ "$g" == suite:* ]]; then run_suite "$g" "$label"; return; fi
  local d="$RUNDIR/$label" s; s=$(stamp)
  cp -a "$SEED" "$d" && rm -f "$d/.seeded"
  mkdir -p "$d/build/tmp" "$d/home"
  # Older revs reset PATH in self_host_gen2.sh to /usr/bin first, so a
  # shared host's system clang (no Apple-flag mapping) linked gen2 and failed on -dead_strip.
  # Same one-line PATH fix the newer script carries; harness only, not compiler source.
  # Those revisions predate scripts/stage1_build_support/ and keep the script at the top of scripts/.
  [[ ! -f "$d/scripts/self_host_gen2.sh" ]] ||
    grep -q ELISA_TOOL_SHIM_DIR "$d/scripts/self_host_gen2.sh" 2>/dev/null ||
    sed -i 's|^export PATH="/usr/bin:/bin:|export PATH="${ELISA_TOOL_SHIM_DIR:+$ELISA_TOOL_SHIM_DIR:}/usr/bin:/bin:|' "$d/scripts/self_host_gen2.sh"
  (
    cd "$d"
    export REPO_ROOT="$d" ELISA_CORE="$S0" ELISACORE_BIN="$S0BIN" ELISA_S0_REAL="$S0BIN"
    [[ -x "$d/tools/s0cache" ]] && export ELISACORE_BIN="$d/tools/s0cache"
    export ELISA_STAGE1_BIN="$d/bin/elisac-stage1" ELISA_RUNTIME_OBJ="$d/build/runtime/elisacore_runtime.o"
    export TMPDIR="$d/build/tmp" HOME="$d/home" ELISA_STAGE1_MAX_RSS_KB="${ELISA_STAGE1_MAX_RSS_KB:-16777216}"
    export ELISA_JOBS=$per ELISA_GATE_JOBS=$per ELISA_INTERNAL_JOBS=$per \
      ELISA_DIAG_JOBS=$per ELISA_ACCEPT_JOBS=$per ELISA_CORPUS_JOBS=$per ELISA_LOCAL_JOBS=$per
    bash "$(gate_script . "$g")"
  ) > "$RUNDIR/$label.log" 2>&1
  echo $? > "$RUNDIR/$label.rc"; echo $(( $(stamp) - s )) > "$RUNDIR/$label.secs"
  echo "  done $g rc=$(cat "$RUNDIR/$label.rc") $(cat "$RUNDIR/$label.secs")s"
}

# A suite is run_all.sh under a profile: suite:full, suite:quick, suite:only:GLOB,GLOB...
# (commas stand for the spaces between globs). It runs in a work tree whose path stays the same
# from run to run, one suite at a time per (stage0, LLVM, opt): the Stage0 answers cached in
# $W/cache/s0cache are keyed by the paths they were asked about, so a fresh path per run would
# ask Stage0 everything again. The work tree keeps the gate's result cache and measured times.
run_suite() {
  local g="$1" label="$2" s profile key work
  s=$(stamp); profile="${g#suite:}"; profile="${profile//,/ }"
  key="$s0-llvm-$LLVM_KEY$OPT"; work="$W/work/$key"
  (
    flock 9
    kept="$W/work/.kept-$key"
    rm -rf "$kept" && mkdir -p "$kept"
    for path in build/.gate-cache build/gate-timings.tsv build/gate-memory.tsv; do
      [[ -e "$work/$path" ]] && mv "$work/$path" "$kept/$(basename "$path")"
    done
    rm -rf "$work" && cp -a "$SEED" "$work" && rm -f "$work/.seeded" || exit 2
    for path in build/.gate-cache build/gate-timings.tsv build/gate-memory.tsv; do
      [[ -e "$kept/$(basename "$path")" ]] && mv "$kept/$(basename "$path")" "$work/$path"
    done
    rm -rf "$kept"
    mkdir -p "$work/build/tmp" "$work/home"
    cd "$work" || exit 2
    export REPO_ROOT="$work" ELISA_CORE="$S0"
    export ELISACORE_BIN="$S0BIN" ELISA_STAGE1_BIN="$work/bin/elisac-stage1"
    export ELISA_RUNTIME_OBJ="$work/build/runtime/elisacore_runtime.o"
    # A compile of the gate stops at 16 GB, near twice what Stage1 compiling itself needs:
    # with many checks at once, a few compiles that keep allocating up to a larger limit
    # would take the whole host's memory.
    export TMPDIR="$work/build/tmp" HOME="$work/home" ELISA_STAGE1_MAX_RSS_KB="${ELISA_STAGE1_MAX_RSS_KB:-16777216}"
    # The pool: what memory allows, at most this suite's share of the host. run_all.sh splits
    # each sweep into more shards on a wide pool and gives each check its share of the cores.
    source test/parity/shared/gate_runner/gate_memory_jobs.sh
    local jobs; jobs="$(gate_jobs_by_memory)"; (( jobs > per )) && jobs=$per
    export ELISA_GATE_JOBS="$jobs"
    echo "suite $profile: $jobs checks at a time in $work"
    status=0; bash test/parity/run_all.sh --profile "$profile" || status=$?
    # The mirror copies <label>/build/gate-failures, and the checks' measured times and memory
    # peaks for test/parity/shared/gate_runner/gate_{timings,memory}.tsv, to the Mac.
    mkdir -p "$RUNDIR/$label/build"
    if [[ -d build/gate-failures ]]; then
      cp -a build/gate-failures "$RUNDIR/$label/build/"
    fi
    for measured in build/gate-timings.tsv build/gate-memory.tsv; do
      [[ -f "$measured" ]] && cp "$measured" "$RUNDIR/$label/build/"
    done
    exit "$status"
  ) 9>"$W/locks/work-$key.lock" > "$RUNDIR/$label.log" 2>&1
  echo $? > "$RUNDIR/$label.rc"; echo $(( $(stamp) - s )) > "$RUNDIR/$label.secs"
  echo "  done $g rc=$(cat "$RUNDIR/$label.rc") $(cat "$RUNDIR/$label.secs")s"
}

gate_pids=()
running=0
for g in "${GATES[@]}"; do
  label="$(gate_label "$g")"
  if [[ "$g" != suite:* && -z "$(gate_script "$SEED" "$g")" ]]; then
    echo "missing test/parity/**/$g.sh" > "$RUNDIR/$label.log"; echo 127 > "$RUNDIR/$label.rc"; echo 0 > "$RUNDIR/$label.secs"; continue
  fi
  if (( running >= slots )); then wait -n; running=$((running - 1)); fi
  run_gate "$g" & gate_pids+=($!); running=$((running + 1))
done
# Wait for the gates alone: the sampler runs until the rc file exists, which finish writes
# after the summary, so a bare `wait` would wait for it forever.
(( ${#gate_pids[@]} )) && wait "${gate_pids[@]}"
kill "$sampler_pid" 2>/dev/null; wait "$sampler_pid" 2>/dev/null
exec 8>&-

# --- summary -----------------------------------------------------------------------------
# host_invalid.txt: "<gate> <row>" lines; a FAIL row naming such a row becomes SKIP-HOST and
# the gate passes if nothing else failed.
overall=0
echo; printf '%-28s %-10s %6s  %s\n' GATE VERDICT SECS DETAIL
for g in "${GATES[@]}"; do
  label="$(gate_label "$g")"
  log="$RUNDIR/$label.log"; rc=$(cat "$RUNDIR/$label.rc"); secs=$(cat "$RUNDIR/$label.secs")
  if [[ "$g" == suite:* ]]; then
    # run_all.sh ends with its verdict and, when it failed, one `  - NAME` line per check.
    verdict=PASS; [[ "$rc" == 0 ]] || { verdict=FAIL; overall=1; }
    printf '%-28s %-10s %6s  %s\n' "$g" "$verdict" "$secs" "$(grep -E '^stage1 parity gate' "$log" | tail -1 | cut -c1-110)"
    [[ "$verdict" == FAIL ]] && { grep -E '^  - ' "$log" | head -40 | sed 's/^/    /'; grep -q '^stage1 parity gate' "$log" || tail -8 "$log" | sed 's/^/      /'; }
    continue
  fi
  mapfile -t fails < <(grep -E '^\s*FAIL[ :]' "$log" | grep -v '^\s*FAIL: unknown command' || true)
  skips=0; real=()
  for f in "${fails[@]}"; do
    row=$(sed -E 's/^\s*FAIL:? ([^: ]+).*/\1/' <<<"$f")
    if awk -v g="$g" -v r="$row" '$1==g && $2==r {found=1} END {exit !found}' "$RUNDIR/host_invalid.txt"; then
      skips=$((skips+1))
    else real+=("$f"); fi
  done
  verdict=PASS
  if [[ "$rc" != 0 ]]; then
    if (( skips > 0 && ${#real[@]} == 0 )) && ! grep -q "check helper was undefined" "$log"; then verdict=PASS; else verdict=FAIL; fi
  fi
  (( skips > 0 )) && verdict="$verdict+SKIP-HOST($skips)"
  [[ "$verdict" == FAIL* ]] && overall=1
  last=$(grep -v "warning:" "$log" | grep -E "OK|FAIL|PASS|passed|mismatch" | tail -1 | cut -c1-110)
  printf '%-28s %-10s %6s  %s\n' "$g" "$verdict" "$secs" "$last"
  if [[ "$verdict" == FAIL* ]]; then
    if (( ${#real[@]} )); then printf '      %s\n' "${real[@]:0:8}"; else grep -v "warning:" "$log" | tail -6 | sed 's/^/      /'; fi
  fi
done
finish $overall
