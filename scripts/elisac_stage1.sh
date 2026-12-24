#!/usr/bin/env bash
_elisac_script="${BASH_SOURCE[0]}"; [[ "$_elisac_script" == */* ]] || _elisac_script="./$_elisac_script"
. "${_elisac_script%/*}/platform.sh"  # host flags/paths: scripts/platform.sh
# Host-facing entry point for the stage1 product compiler.
#
# Since §4.6 this parses NOTHING. `bin/elisac-stage1` is the compiler's only front door:
# every flag, every emit mode, include expansion, linking, the WASM packaging and the
# Python extension pipeline are its own. What is left here is the two jobs that are
# genuinely the host's:
#
#   * the SEED build (`--seed` / `--emit-driver`), which needs a bootstrap compiler, and the refusal to
#     run a product older than the sources it was built from;
#   * running the compiler as a watched child so a runaway compile is killed with a message
#     rather than by the OS — the one thing `exec` cannot do.
#
# Everything else it does is hand the driver the toolchain paths it resolved: the LLVM
# installation that matches the C API the product was built against, and the repository
# root.
#
# Usage:
#   elisac_stage1.sh -o out.o source.elisa
#   elisac_stage1.sh -emit wasm -o demo.wasm source.elisa
#   elisac_stage1.sh --seed          # seed build using the selected bootstrap compiler
#   elisac_stage1.sh --rebuild       # seed build using a snapshot of this checkout's stage1 product
#   elisac_stage1.sh --emit-driver   # only build the product binary (needs seed elisac)
#
# The bootstrap compiler is ELISACORE_BIN when set, else ELISA_CORE/compiler/bin/elisac when
# ELISA_CORE names an Elisa-core checkout, else the Elisa-core checkout beside this one.
set -euo pipefail

# macOS upgrades can leave the selected Xcode SDK/linker in a state that
# requires an interactive license agreement. Prefer the installed Command Line
# Tools for headless compiler gates unless the caller explicitly selected a
# developer directory.
if [[ "$ELISA_HOST_OS" == Darwin && -z "${DEVELOPER_DIR:-}" && -d /Library/Developer/CommandLineTools ]]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

ROOT="$(cd -- "${_elisac_script%/*}/.." && pwd)"
if [[ "${1:-}" == "--rebuild" ]]; then
  exec bash "$ROOT/scripts/stage1_build_support/stage1_rebuild.sh"
fi
BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
# `ELISA_STAGE1_BIN` is a product override, but callers commonly obtain it from
# `command -v elisac-stage1`, which is the installed host wrapper rather than the
# snapshot's product. Started as the product, that wrapper would start this script again,
# without end. A product is never a script, so an override that is one stands for the
# product in this snapshot.
if [[ -n "${ELISA_STAGE1_BIN:-}" && -f "$BIN" ]] && head -c 2 "$BIN" | grep -a -q '^#!'; then
  BIN="$ROOT/bin/elisac-stage1"
fi
# The product started here names this process as its launcher (run_stage1_driver_guarded). If
# this script is what was started, or a script that started this one in turn, the product is a
# wrapper that leads back to it. The compiler itself may start this script for a part of its work.
if [[ -n "${ELISA_STAGE1_LAUNCHER:-}" ]] && { [[ "$ELISA_STAGE1_LAUNCHER" == "$PPID" ]] || { [[ -f "$BIN" ]] && head -c 2 "$BIN" | grep -a -q '^#!'; }; }; then
  echo "error: the compiler \"$BIN\" starts scripts/elisac_stage1.sh, which starts the compiler; set ELISA_STAGE1_BIN to the compiled product" >&2
  exit 2
fi
unset ELISA_STAGE1_LAUNCHER
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
# Keep the host linker in the same LLVM installation as the C API library used to
# build the stage1 product. Apple clang can link ordinary objects, but it may not
# parse textual IR printed by a newer Homebrew LLVM (for example, LLVM 22 emits
# attributes Apple clang 21 does not understand).
LLVM_BIN_DIR="${ELISA_LLVM_BIN_DIR:-$(dirname -- "$LLVM_CONFIG")}"
ELISA_CLANG_TOOL="${ELISA_CLANG:-$LLVM_BIN_DIR/clang}"
if [[ ! -x "$ELISA_CLANG_TOOL" ]]; then
  ELISA_CLANG_TOOL="$(command -v clang || true)"
fi
if [[ -x "$ELISA_CLANG_TOOL" ]]; then
  export ELISA_CLANG="$ELISA_CLANG_TOOL"
fi
# `ELISA_RUNTIME_OBJ=none` is an explicit product-link mode: emit only the
# module object so a dependency graph can provide one shared Elisa runtime
# archive. An unset value retains the normal standalone archive behavior.
ELISA_OMIT_RUNTIME=0
if [[ "${ELISA_RUNTIME_OBJ:-}" == "none" ]]; then
  ELISA_OMIT_RUNTIME=1
fi
# Prefer LLVM's archive tool on macOS. `/usr/bin/ar` is an Xcode shim and
# refuses to run until the machine-wide Xcode license has been accepted.
if [[ -z "${ELISA_AR:-}" ]]; then
  if [[ -x "$LLVM_BIN_DIR/llvm-ar" ]]; then
    export ELISA_AR="$LLVM_BIN_DIR/llvm-ar"
  else
    export ELISA_AR="$(command -v ar || true)"
  fi
fi
# Prefer the canonical Elisa-core checkout in both a top-level compiler checkout
# and a nested profiler worktree. The old `../stage0/.../elisac-local` default
# named a worktree that no longer exists, while a single fixed `../../` depth is
# wrong for `elisa-compiler-worktrees/profiler`. Callers can still select an
# explicit compiler with ELISACORE_BIN, or an Elisa-core checkout with ELISA_CORE, as the
# other build scripts do.
if [[ -n "${ELISACORE_BIN:-}" ]]; then
  BOOTSTRAP_BIN="$ELISACORE_BIN"
elif [[ -n "${ELISA_CORE:-}" ]]; then
  BOOTSTRAP_BIN="$ELISA_CORE/compiler/bin/elisac"
else
  BOOTSTRAP_BIN=""
  # Inside a linked worktree (.claude/worktrees/*) the relative paths below miss; the main
  # checkout is the parent of the shared git dir.
  # Installed snapshots intentionally omit .git. Treat that as the standalone
  # compiler root instead of letting set -e abort the product launcher.
  main_checkout="$(cd "$ROOT" && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main_checkout="${main_checkout%/.git}"
  # A snapshot lives outside its source checkout, but records that checkout in
  # SNAPSHOT. Prefer its sibling Stage0 when it is still available.
  snapshot_source=""
  if [[ -f "$ROOT/SNAPSHOT" ]]; then
    snapshot_source="$(sed -n 's/^from:[[:space:]]*//p' "$ROOT/SNAPSHOT" | head -n 1)"
  fi
  for bootstrap_candidate in \
      "${snapshot_source:-$ROOT}/../../Go projects/Elisa-core/compiler/bin/elisac" \
      "${main_checkout:-$ROOT}/../../Go projects/Elisa-core/compiler/bin/elisac" \
      "$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac" \
      "$ROOT/../../../Go projects/Elisa-core/compiler/bin/elisac"; do
    if [[ -x "$bootstrap_candidate" ]]; then
      BOOTSTRAP_BIN="$bootstrap_candidate"
      break
    fi
  done
  BOOTSTRAP_BIN="${BOOTSTRAP_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
fi
# The compiler's own source still uses the Arena type and `in OWNER:` blocks, which user
# code may not. Building the compiler lifts that restriction; compiling a program does not.
case "${1:-}" in
  --seed|--rebuild|--emit-driver) export ELISACORE_STD_INTERNALS=1 ;;
esac
# Whether stage0 accepts a store through a call depends on how it deals the functions out to its
# workers, so the same sources can pass with some counts and fail with others. One worker always
# gives the same answer. It is no slower for this program and needs less memory.
case "${1:-}" in
  --seed|--emit-driver) export ELISA_PARALLEL_BODIES="${ELISA_PARALLEL_BODIES:-1}" ;;
esac
# Run this script's seed in a bounded process group that ends at the given deadline.
seed_within() {
  ELISA_TIMEOUT_LIBRARY_PATH_SET="${LIBRARY_PATH+x}" \
  ELISA_TIMEOUT_LIBRARY_PATH_VALUE="${LIBRARY_PATH-}" \
  ELISA_TIMEOUT_SDKROOT_SET="${SDKROOT+x}" \
  ELISA_TIMEOUT_SDKROOT_VALUE="${SDKROOT-}" \
    "$ELISA_TOOL_PYTHON" "$ROOT/scripts/run_with_timeout.py" "$1" -- "$BASH" "${BASH_SOURCE[0]}" "${@:2}"
}
# An outer rebuild supervisor owns the process group and its deadline.
if [[ "${1:-}" == "--seed" && "${ELISA_STAGE1_SEED_TIMEOUT_WRAPPED:-0}" != "1" &&
      "${ELISA_REBUILD_SUPERVISED:-0}" != "1" ]]; then
  # setup_local_compilers.sh supplies this marker so aggregate RSS/footprint
  # accounting includes every child in its bounded process group. Direct
  # developer-script invocations get the deadline of stage1_seed_deadline.py:
  # five seconds after edits, an hour from cold caches.
  export ELISA_STAGE1_SEED_TIMEOUT_WRAPPED=1
  # The deadline bounds the build, not the wait for another seed's turn: wait for the host
  # lock first. The seed waits again if another one takes the lock in between.
  seed_host_lock="${ELISA_STAGE1_GLOBAL_SEED_LOCK_DIR:-/tmp/elisac-stage1-global-seed.lock}"
  seed_host_lock_announced=0
  while [[ "${ELISA_STAGE1_SEED_WAIT:-1}" != 0 && -f "$seed_host_lock/pid" ]]; do
    seed_host_lock_pid="$(<"$seed_host_lock/pid")" || break
    [[ "$seed_host_lock_pid" =~ ^[1-9][0-9]*$ ]] && kill -0 "$seed_host_lock_pid" 2>/dev/null || break
    if [[ "$seed_host_lock_announced" == 0 ]]; then
      echo "seed: waiting for the Elisa self-host seed of pid $seed_host_lock_pid to finish (ELISA_STAGE1_SEED_WAIT=0 refuses instead)" >&2
      seed_host_lock_announced=1
    fi
    sleep 5
  done
  seed_deadline="$("$ELISA_TOOL_PYTHON" "$ROOT/scripts/stage1_build_support/stage1_seed_deadline.py" "$BIN" "$BOOTSTRAP_BIN" "$LLVM_CONFIG")" ||
    seed_deadline=5
  # A seed stops at each checkpoint Stage0 saves (status 75), at the latest when its slice
  # ends: five seconds after edits, the whole hour from cold caches. Resume it from the
  # checkpoint until it finishes or the hour is spent, so a seed after edits that misses
  # five seconds says so and goes on instead of handing the resume to its caller. When a run
  # comes no further than the one before it, the next one does not stop.
  . "$ROOT/scripts/stage1_build_support/stage0_progress.sh"
  export ELISA_STAGE1_SEED_PROGRESS="$(mktemp "${TMPDIR:-/tmp}/elisac-stage1-progress.XXXXXX")"
  trap 'rm -f "$ELISA_STAGE1_SEED_PROGRESS"' EXIT
  seed_reached=""
  seed_budget=3600
  seed_started="$SECONDS"
  seed_status=75
  seed_slow_announced=0
  while [[ "$seed_status" == 75 ]]; do
    seed_remaining=$((seed_budget - (SECONDS - seed_started)))
    if [[ "$seed_remaining" -le 0 ]]; then
      echo "seed: the seed did not finish within ${seed_budget}s" >&2
      exit 124
    fi
    seed_slice=$((seed_deadline < seed_remaining ? seed_deadline : seed_remaining))
    seed_status=0
    seed_within "$seed_slice" "$@" || seed_status=$?
    if [[ "$seed_status" == 75 && "$seed_deadline" -le 5 && "$seed_slow_announced" == 0 ]]; then
      echo "seed: the seed after edits took more than ${seed_deadline}s; resuming from its checkpoint" >&2
      seed_slow_announced=1
    elif [[ "$seed_status" == 75 ]]; then
      echo "seed: resuming the seed from its saved checkpoint" >&2
    fi
    if [[ "$seed_status" == 75 ]]; then
      seed_progress="$(<"$ELISA_STAGE1_SEED_PROGRESS")"
      if ! stage0_got_further "$seed_reached" "$seed_progress"; then
        echo "seed: Stage0 stopped where it had stopped before; the next run goes on to the end" >&2
        export ELISACORE_ANALYSIS_BOOTSTRAP=0
        seed_deadline="$seed_budget"
      fi
      seed_reached="${seed_progress:-$seed_reached}"
    fi
  done
  exit "$seed_status"
fi
# Host predicates for the product's `static if ELISA_TARGET_OS_*` / `PLATFORM_*` consts and
# the project system's platform key (see register_target_consts / host_platform_name). stage0
# reads runtime.GOOS; the self-hosted compiler reads these flags, exported once here.
# ELISA_HOST_WINDOWS may also be set by hand to cross-compile for Windows.
elisa_export_host_predicates
# Include expansion is a host-side Python step. Resolve the same interpreter selected by
# `PYTHON_BIN` (including a command name such as `python3.14`) before any emit mode runs so
# custom toolchains are honored consistently by the wrapper and its recursive invocations.
resolve_python_tools() {
  PYTHON_HOST="${PYTHON_BIN:-$(command -v python3 || true)}"
  if [[ -n "${PYTHON_BIN:-}" && "$PYTHON_BIN" != */* ]]; then
    PYTHON_HOST="$(command -v "$PYTHON_BIN" || true)"
  fi
  PYTHON_CONFIG_HOST="${PYTHON_CONFIG:-}"
  if [[ -n "${PYTHON_CONFIG_HOST}" && "$PYTHON_CONFIG_HOST" != */* ]]; then
    PYTHON_CONFIG_HOST="$(command -v "$PYTHON_CONFIG_HOST" || true)"
  elif [[ -z "${PYTHON_CONFIG_HOST}" && -n "${PYTHON_BIN:-}" ]]; then
    python_config_sibling="${PYTHON_HOST}-config"
    if [[ -x "$python_config_sibling" ]]; then
      PYTHON_CONFIG_HOST="$python_config_sibling"
    else
      PYTHON_CONFIG_HOST="$(command -v python3-config || true)"
    fi
  elif [[ -z "${PYTHON_CONFIG_HOST}" ]]; then
    PYTHON_CONFIG_HOST="$(command -v python3-config || true)"
  fi

}

validate_python_toolchain() {
  # A generic `python3-config` on PATH is not guaranteed to belong to the
  # interpreter selected above.  On this host `/usr/bin/python3` is Python 3.9
  # while Homebrew's `python3-config` is Python 3.14; mixing those headers with
  # the selected runtime produces an extension that compiles but fails at import
  # time (for example with an unresolved `_PyObject_DelAttrString`).  Reject an
  # explicitly supplied mismatch and discard an implicit one so the pymodule-so
  # path can derive the include directory from the selected interpreter itself.
  if [[ -x "$PYTHON_HOST" && -x "$PYTHON_CONFIG_HOST" ]]; then
    python_host_version="$("$PYTHON_HOST" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")' 2>/dev/null || true)"
    python_config_includes="$("$PYTHON_CONFIG_HOST" --includes 2>/dev/null || true)"
    python_config_version="$(printf '%s\n' "$python_config_includes" | sed -nE 's/.*python([0-9]+)\.([0-9]+).*/\1.\2/p' | head -n 1)"
    if [[ -n "$python_host_version" && -n "$python_config_version" && "$python_host_version" != "$python_config_version" ]]; then
      if [[ -n "${PYTHON_CONFIG:-}" ]]; then
        echo "python toolchain mismatch: $PYTHON_HOST is Python $python_host_version but $PYTHON_CONFIG is Python $python_config_version" >&2
        exit 2
      fi
      PYTHON_CONFIG_HOST=""
    fi
  fi
}
resolve_python_tools

# Include expansion is the DRIVER's (expand_includes in src/driver/elisac.elisa): it walks
# the include graph itself, publishes the original-file line map and the stage0 offset map,
# and decides the `# smt` and trusted-std facts from its own expanded buffer. The Python
# flattener that lived here counted CHARACTERS where stage0 counts BYTES, so its offset map
# was wrong on any non-ASCII source (§4.1).

terminate_guarded_pid() {
  local pid="$1" ticks=0
  kill -TERM "$pid" 2>/dev/null || true
  while kill -0 "$pid" 2>/dev/null && [[ "$ticks" -lt 20 ]]; do
    sleep 0.1
    ticks=$((ticks + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL "$pid" 2>/dev/null || true
  fi
  wait "$pid" 2>/dev/null || true
}

source "$ROOT/scripts/process_rss.sh"

if [[ "${1:-}" == "--seed" ]]; then
  # Only a seed needs the seed half of this script.
  source "$ROOT/scripts/elisac_stage1_seed.sh"
  export ELISA_STAGE1_SEED_BOOTSTRAP_BIN="$BOOTSTRAP_BIN"
  export ELISA_STAGE1_SEED_CLANG="$ELISA_CLANG_TOOL"
  # Identifying the bootstrap compiler reads only its provenance, so it runs beside the
  # write snapshot below.
  if [[ -z "${ELISA_STAGE1_SEED_BOOTSTRAP_KIND:-}" ]]; then
    exec 3< <(elisa_stage1_provenance bootstrap-kind "$BOOTSTRAP_BIN")
  fi
  # The freshness proof hashes Stage0's sources and binary (~0.4 s). It runs beside
  # the build; seed_build joins it before linking, so a stale Stage0 still never
  # publishes a product.
  # seed_build captures the check in its private staging directory,
  # so its messages can be replayed without interleaving compiler diagnostics.
  # A stat-only write snapshot anchors the input fingerprint before the build reads
  # anything; the full (content and toolchain) fingerprint is computed beside the
  # build. seed_build joins it and requires both it and the tree after the build to
  # match the anchor, so a write at any point of the build still refuses publication.
  ELISA_STAGE1_SEED_WRITES="$(elisa_stage1_provenance write-fingerprint "$ROOT")"
  if [[ -z "${ELISA_STAGE1_SEED_BOOTSTRAP_KIND:-}" ]]; then
    read -r ELISA_STAGE1_SEED_BOOTSTRAP_KIND <&3 || true
    exec 3<&-
  fi
  case "${ELISA_STAGE1_SEED_BOOTSTRAP_KIND:-}" in
    stage0|stage1) ;;
    *) echo "seed: ELISA_STAGE1_SEED_BOOTSTRAP_KIND must be stage0 or stage1" >&2; exit 2 ;;
  esac
  export ELISA_STAGE1_SEED_BOOTSTRAP_KIND
  seed_build
  exit 0
fi

if [[ ! -x "$BIN" ]]; then
  echo "stage1 product binary missing: $BIN (run: $0 --seed once)" >&2
  exit 2
fi

# Provenance is a driver diagnostic, not part of the emitted program/report. The guard is not
# started at all when it would only say yes at once: freshness checks are switched off, or the
# parity gate already checked this very product (see scripts/assert_stage1_fresh.sh).
stage1_fresh_known=0
if [[ "${ELISA_ALLOW_STALE_STAGE1:-0}" == 1 ]]; then
  stage1_fresh_known=1
elif [[ -n "${ELISA_GATE_FRESH_STAGE1:-}" && "$BIN" == "${ELISA_GATE_FRESH_STAGE1%%|*}" ]]; then
  stage1_gate_reference="${ELISA_GATE_FRESH_STAGE1#*|}"
  if [[ -f "$stage1_gate_reference" && ! "$BIN" -nt "$stage1_gate_reference" && ! "$BIN" -ot "$stage1_gate_reference" ]]; then
    stage1_fresh_known=1
  fi
fi
if (( ! stage1_fresh_known )); then
  bash "$ROOT/scripts/assert_stage1_fresh.sh" "$BIN" >&2
fi

run_stage1_driver_guarded() {
  local driver_pid watcher_pid driver_rc=0 watcher_rc=0
  local driver_max_rss_kb="${ELISA_STAGE1_MAX_RSS_KB:-$PROCESS_STAGE1_MAX_RSS_KB}"
  local driver_rss_poll_seconds="${ELISA_STAGE1_RSS_POLL_SECONDS:-0.05}"
  # Ordinary CLI requests never consume stdin. Persistent session subcommands own line
  # protocols, so preserve the caller's stream only for those explicit modes.
  if [[ "${driver_args[0]:-}" == "semantic-session" || "${driver_args[0]:-}" == "compile-session" ]]; then
    ELISA_STAGE1_LAUNCHER="$$" "$BIN" "${driver_args[@]+${driver_args[@]}}" <&0 &
  else
    ELISA_STAGE1_LAUNCHER="$$" "$BIN" "${driver_args[@]+${driver_args[@]}}" </dev/null &
  fi
  driver_pid=$!
  # The memory guard runs in a watcher beside the compiler, and this shell waits on the
  # compiler itself, so the wrapper returns the moment the compiler exits instead of at the
  # watcher's next poll. The watcher's polls back off from 2 ms up to the configured
  # interval, so a runaway compile still meets a full-interval poll within a few iterations.
  # Polls are fork-free on Linux (scripts/process_rss.sh). A watcher that stops the
  # compiler exits 125, which this function returns.
  (
    driver_peak=0
    driver_poll_us=2000
    process_seconds_to_us "$driver_rss_poll_seconds"
    driver_poll_cap_us="$PROCESS_US"
    while kill -0 "$driver_pid" 2>/dev/null; do
      process_observe "$driver_pid"
      driver_rss="$PROCESS_RSS_KB"
      if [[ -n "$driver_rss" && "$driver_rss" -gt "$driver_peak" ]]; then
        driver_peak="$driver_rss"
      fi
      if [[ -n "$driver_rss" && "$driver_rss" -gt "$driver_max_rss_kb" ]]; then
        echo "stage1: memory guard stopped pid $driver_pid at ${driver_rss} KB (limit ${driver_max_rss_kb} KB; peak ${driver_peak} KB)" >&2
        terminate_guarded_pid "$driver_pid"
        exit 125
      fi
      process_us_to_seconds "$driver_poll_us"
      process_sleep "$PROCESS_SECONDS"
      driver_poll_us=$(( driver_poll_us * 2 ))
      (( driver_poll_us > driver_poll_cap_us )) && driver_poll_us="$driver_poll_cap_us"
    done
    exit 0
  ) &
  watcher_pid=$!
  wait "$driver_pid" || driver_rc=$?
  # A compiler that ended on a signal may have been stopped by the watcher: wait for its
  # verdict. Any other exit stops the watcher at once.
  if (( driver_rc < 128 )) && kill -0 "$watcher_pid" 2>/dev/null; then
    kill "$watcher_pid" 2>/dev/null || true
    wait "$watcher_pid" 2>/dev/null || true
    return "$driver_rc"
  fi
  wait "$watcher_pid" 2>/dev/null || watcher_rc=$?
  (( watcher_rc == 125 )) && return 125
  return "$driver_rc"
}

# The toolchain the driver cannot discover for itself, and the root every path-relative
# default hangs off. Exported rather than passed as flags because the driver re-invokes
# ITSELF for the WASM runtime object and the auto-built pymodule runtime, and those
# children must resolve the same tools.
export ELISA_STAGE1_ROOT="${ELISA_STAGE1_ROOT:-$ROOT}"
export ELISA_STAGE1_SELF="${ELISA_STAGE1_SELF:-$BIN}"
export ELISA_LLVM_BIN_DIR="${ELISA_LLVM_BIN_DIR:-$LLVM_BIN_DIR}"
[[ -x "$ELISA_CLANG_TOOL" ]] && export ELISA_CLANG="${ELISA_CLANG:-$ELISA_CLANG_TOOL}" || true
if (( ELISA_OMIT_RUNTIME )); then
  export ELISA_RUNTIME_OBJ=""
elif [[ -z "${ELISA_RUNTIME_OBJ:-}" ]]; then
  export ELISA_RUNTIME_OBJ="$ROOT/build/runtime/elisacore_runtime.o"
fi
resolve_python_tools
[[ -n "${PYTHON_HOST:-}" ]] && export PYTHON_BIN="${PYTHON_BIN:-$PYTHON_HOST}" || true
# PYTHON_CONFIG is exported ONLY when the caller named one. An implicit `python3-config`
# from PATH need not belong to the selected interpreter, and the driver refuses a
# mismatched pair by name — so handing it one we merely guessed at would turn a working
# build into an error. Absent it, the driver derives the headers from the interpreter.
[[ -n "${PYTHON_CONFIG:-}" ]] && export PYTHON_CONFIG || true

driver_args=("$@")

# Opt-in content-addressed object cache (ELISA_STAGE1_CACHE=1; ELISA_STAGE1_CACHE_DIR
# selects a directory, default ~/.cache/elisac-stage1). Only a plain object compile
# (`-o OUT` with no `-emit` other than obj) is cached. The key covers these inputs:
# the product binary, the argument vector with OUT
# normalised, every ELISA_* variable, every file of the source's include graph
# (`-emit deps`), and the standard library tree the driver may pull in implicitly.
# A hit restores the object and replays both diagnostic streams; a miss compiles
# and stores the object plus diagnostics. The product provenance manifest is
# part of the key because it records selected LLVM toolchain artifacts; a
# reseed after an in-place LLVM update must not reuse objects from the old ABI.
# Loader-variable overrides decline admission. Selected artifact provenance does
# not prove actual mapped-image identity or close ambient loader configuration.
# Products outside this tree and explicit stale-product runs skip the cache because
# assert_stage1_fresh.sh cannot attest their manifest.
# Integrity metadata is mandatory;
# legacy, partial, or corrupted entries take the ordinary compile path.
stage1_cache_key=""
stage1_cache_base_key=""
stage1_cache_dependency_identity=""
stage1_cache_dir=""
stage1_cache_out=""
stage1_cache_output_state=""
# Every ELISACORE_* too: codegen reads ELISACORE_FAST_MATH, _STRICT_FP, _NOALIAS_MUTABLE_REFS,
# _FORCE_BOUNDS_CHECK, _OVERFLOW, _TARGET_CPU, ... from the environment, and a caller may set
# them directly instead of through the CLI flags that are already in the argument vector.
stage1_cache_environment() {
  python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" environment-key
}
stage1_cache_prepare() {
  [[ "${ELISA_STAGE1_CACHE:-0}" == 1 ]] || return 1
  [[ "${ELISA_ALLOW_STALE_STAGE1:-0}" != 1 ]] || return 1
  # Selected provenance does not attest loader overrides or their referenced bytes.
  # Inspect shell variable names without invoking another dynamically loaded tool.
  # Conservatively include unexported and empty-valued variables too.
  local loader_override
  for loader_override in "${!LD_@}" "${!DYLD_@}"; do
    [[ -z "$loader_override" ]] || return 1
  done
  [[ ! -L "$BIN" ]] || return 1
  local normalized_bin normalized_root
  normalized_bin="$(cd -- "$(dirname -- "$BIN")" 2>/dev/null && pwd -P)/$(basename -- "$BIN")" || return 1
  normalized_root="$(cd -- "$ROOT" 2>/dev/null && pwd -P)" || return 1
  case "$normalized_bin" in
    "$normalized_root/bin/"*) ;;
    *) return 1 ;;
  esac
  local index=0 count=${#driver_args[@]} arg emit="obj" source="" source_count=0 emit_count=0 output_count=0
  local provenance_file="${BIN}.provenance.json"
  local -a normalized=() auxiliary_inputs=() dependency_args=()
  while (( index < count )); do
    arg="${driver_args[index]}"
    case "$arg" in
      -o)
        (( output_count += 1 ))
        (( index + 1 < count )) || return 1
        stage1_cache_out="${driver_args[index + 1]:-}"
        [[ -n "$stage1_cache_out" ]] || return 1
        normalized+=("-o" "@OUT@")
        index=$((index + 2))
        continue
        ;;
      -fprofile-use)
        [[ -n "${driver_args[index + 1]:-}" ]] || return 1
        auxiliary_inputs+=("${driver_args[index + 1]}")
        normalized+=("$arg" "${driver_args[index + 1]}")
        index=$((index + 2))
        continue
        ;;
      -emit)
        (( emit_count += 1 ))
        (( index + 1 < count )) || return 1
        emit="${driver_args[index + 1]:-}"
        normalized+=("$arg" "$emit")
        index=$((index + 2))
        continue
        ;;
      *.elisa|*.elisai)
        source="$arg"
        (( source_count += 1 ))
        ;;
    esac
    normalized+=("$arg")
    index=$((index + 1))
  done
  [[ "$emit" == obj && "$emit_count" -le 1 && "$output_count" == 1 && "$source_count" == 1 && -n "$source" ]] || return 1
  # A cache-hit rename must preserve the ordinary output's mode semantics and must not
  # replace a symlink, multiply-linked file, or other non-regular destination.
  stage1_cache_output_state="$(python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" output-state "$stage1_cache_out" 2>/dev/null)" || return 1
  [[ -f "$provenance_file" && -r "$provenance_file" ]] || return 1
  stage1_cache_dir="${ELISA_STAGE1_CACHE_DIR:-$HOME/.cache/elisac-stage1}"
  stage1_cache_base_key="$(
    {
      printf 'elisac-stage1-object-cache v6\n'
      printf 'cwd=%s\0' "$(pwd -P)" || exit 1
      shasum -a 256 "$BIN" "$provenance_file" | cut -d' ' -f1 || exit 1
      shasum -a 256 "$ROOT/scripts/elisac_stage1.sh" "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" "$ROOT/scripts/platform.sh" | cut -d' ' -f1 || exit 1
      printf '%s\0' "${normalized[@]}"
      printf '\n'
      stage1_cache_environment || exit 1
      # Recomputed before restore/publication too: a stable selector must not
      # conceal an in-place linker replacement or a changed developer toolchain.
      python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" merger-key 2>/dev/null || exit 1
      if (( ${#auxiliary_inputs[@]} > 0 )); then
        shasum -a 256 "${auxiliary_inputs[@]}" || exit 1
      fi
      (cd "$ROOT" && find elisacore_std -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256) || exit 1
    } | shasum -a 256 | cut -d' ' -f1
  )" || return 1
  [[ "$stage1_cache_base_key" =~ ^[0-9a-f]{64}$ ]] || return 1

  local dependency_index="$stage1_cache_dir/dependencies/$stage1_cache_base_key.json"
  local dependency_state="" dependency_graph="" dependency_identity=""
  dependency_state="$(python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" dependency-key "$dependency_index" "$stage1_cache_base_key" "$source" 2>/dev/null)" || dependency_state=""
  if [[ "$dependency_state" =~ ^([0-9a-f]{64})[[:space:]]([0-9a-f]{64})$ ]]; then
    dependency_graph="${BASH_REMATCH[1]}"
    dependency_identity="${BASH_REMATCH[2]}"
  else
    local deps_file snapshot_file verify_file emit_seen=0 deps_output_index=-1 dependency_arg_index
    deps_file="$(mktemp "${TMPDIR:-/tmp}/elisac-stage1-deps.XXXXXX")" || return 1
    snapshot_file="$(mktemp "${TMPDIR:-/tmp}/elisac-stage1-dependency-snapshot.XXXXXX")" || { rm -f "$deps_file"; return 1; }
    index=0
    while (( index < count )); do
      arg="${driver_args[index]}"
      case "$arg" in
        -o)
          dependency_args+=("-o" "$deps_file")
          index=$((index + 2))
          continue
          ;;
        -emit)
          dependency_args+=("-emit" "deps")
          emit_seen=1
          index=$((index + 2))
          continue
          ;;
      esac
      dependency_args+=("$arg")
      index=$((index + 1))
    done
    (( emit_seen )) || dependency_args+=("-emit" "deps")
    for ((dependency_arg_index = 0; dependency_arg_index + 1 < ${#dependency_args[@]}; dependency_arg_index++)); do
      if [[ "${dependency_args[dependency_arg_index]}" == "-o" ]]; then
        deps_output_index=$((dependency_arg_index + 1))
        break
      fi
    done
    if (( deps_output_index < 0 )); then
      rm -f "$deps_file" "$snapshot_file"
      return 1
    fi
    if ! "$BIN" "${dependency_args[@]}" </dev/null >/dev/null 2>&1; then
      rm -f "$deps_file" "$snapshot_file"
      return 1
    fi
    dependency_state="$(python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" dependency-store "$snapshot_file" "$stage1_cache_base_key" "$deps_file" "$source" 2>/dev/null)" || dependency_state=""
    if [[ ! "$dependency_state" =~ ^([0-9a-f]{64})[[:space:]]([0-9a-f]{64})$ || ! -s "$snapshot_file" ]]; then
      rm -f "$deps_file" "$snapshot_file"
      return 1
    fi
    verify_file="$(mktemp "${TMPDIR:-/tmp}/elisac-stage1-deps-verify.XXXXXX")" || { rm -f "$deps_file" "$snapshot_file"; return 1; }
    dependency_args[deps_output_index]="$verify_file"
    if ! "$BIN" "${dependency_args[@]}" </dev/null >/dev/null 2>&1; then
      rm -f "$deps_file" "$snapshot_file" "$verify_file"
      return 1
    fi
    dependency_state="$(python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" dependency-confirm "$snapshot_file" "$dependency_index" "$stage1_cache_base_key" "$verify_file" "$source" 2>/dev/null)" || dependency_state=""
    rm -f "$deps_file" "$snapshot_file" "$verify_file"
    if [[ "$dependency_state" =~ ^([0-9a-f]{64})[[:space:]]([0-9a-f]{64})$ ]]; then
      dependency_graph="${BASH_REMATCH[1]}"
      dependency_identity="${BASH_REMATCH[2]}"
    fi
  fi
  [[ "$dependency_graph" =~ ^[0-9a-f]{64}$ && "$dependency_identity" =~ ^[0-9a-f]{64}$ ]] || return 1
  stage1_cache_dependency_identity="$dependency_identity"
  stage1_cache_key="$(printf '%s\0%s\0%s' 'elisac-stage1-object-cache-key-v6' "$stage1_cache_base_key" "$dependency_graph" | shasum -a 256 | cut -d' ' -f1)" || return 1
  [[ -n "$stage1_cache_key" ]]
}
stage1_cache_publish_if_unchanged() {
  local compiled_key="$stage1_cache_key" compiled_identity="$stage1_cache_dependency_identity"
  # A successful compile can overlap an editor save or dependency regeneration.
  # Keep its output, but publish only under the exact inputs observed at admission.
  stage1_cache_prepare || return 0
  [[ "$stage1_cache_key" == "$compiled_key" && "$stage1_cache_dependency_identity" == "$compiled_identity" ]] || return 0
  # A cache-hit recheck may discover changed inputs and send the wrapper through
  # compilation under a new key. Publish to that key's path, not the earlier hit.
  stage1_cache_entry="$stage1_cache_dir/$stage1_cache_key.o"
  python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" publish "$stage1_cache_entry" "$stage1_cache_out" "$stage1_cache_key" "$stage1_cache_logs/stdout" "$stage1_cache_logs/stderr" || true
}
stage1_cache_restore_if_unchanged() {
  local admitted_key="$stage1_cache_key"
  local admitted_identity="$stage1_cache_dependency_identity"
  local admitted_output_state="$stage1_cache_output_state"
  local restore_template="$stage1_cache_out.cache.XXXXXX"
  local staged_object staged_stdout staged_stderr restore_rc=0 destination="$stage1_cache_out"
  # Keep the staged object beside the requested output so the final rename is atomic.
  # Prefix relative paths so an output beginning with '-' is not parsed as an option.
  case "$restore_template" in /*|./*|../*) ;; *) restore_template="./$restore_template" ;; esac
  case "$destination" in /*|./*|../*) ;; *) destination="./$destination" ;; esac
  staged_object="$(mktemp "$restore_template" 2>/dev/null)" || return 1
  staged_stdout="${staged_object}.stdout"
  staged_stderr="${staged_object}.stderr"
  python3 "$ROOT/scripts/stage1_object_cache/stage1_object_cache.py" restore "$stage1_cache_entry" "$staged_object" "$admitted_key" "$destination" >"$staged_stdout" 2>"$staged_stderr" || restore_rc=$?
  if [[ "$restore_rc" -ne 0 ]]; then
    rm -f "$staged_object" "$staged_stdout" "$staged_stderr"
    return "$restore_rc"
  fi
  if ! stage1_cache_prepare || [[ "$stage1_cache_key" != "$admitted_key" || "$stage1_cache_dependency_identity" != "$admitted_identity" || "$stage1_cache_output_state" != "$admitted_output_state" ]]; then
    rm -f "$staged_object" "$staged_stdout" "$staged_stderr"
    return 1
  fi
  # stage1_cache_prepare rechecks the destination identity, link count, and mode after
  # source revalidation so the final rename cannot silently change -o behavior.
  if ! mv -f "$staged_object" "$destination"; then
    rm -f "$staged_object" "$staged_stdout" "$staged_stderr"
    return 1
  fi
  cat "$staged_stderr" >&2
  cat "$staged_stdout"
  rm -f "$staged_stdout" "$staged_stderr"
  return 0
}
if stage1_cache_prepare; then
  stage1_cache_dir="${ELISA_STAGE1_CACHE_DIR:-$HOME/.cache/elisac-stage1}"
  stage1_cache_entry="$stage1_cache_dir/$stage1_cache_key.o"
  stage1_cache_restore_rc=0
  stage1_cache_restore_if_unchanged || stage1_cache_restore_rc=$?
  [[ "$stage1_cache_restore_rc" == 0 ]] && exit 0
  [[ "$stage1_cache_restore_rc" == 1 ]] || exit "$stage1_cache_restore_rc"
  stage1_cache_logs="$(mktemp -d "${TMPDIR:-/tmp}/elisac-stage1-cache-logs.XXXXXX")"
  trap 'rm -rf "$stage1_cache_logs"' EXIT
  stage1_cache_rc=0
  run_stage1_driver_guarded >"$stage1_cache_logs/stdout" 2>"$stage1_cache_logs/stderr" || stage1_cache_rc=$?
  cat "$stage1_cache_logs/stderr" >&2
  cat "$stage1_cache_logs/stdout"
  if [[ "$stage1_cache_rc" -eq 0 && -f "$stage1_cache_out" ]]; then
    stage1_cache_publish_if_unchanged
  fi
  exit "$stage1_cache_rc"
fi

run_stage1_driver_guarded
exit $?
