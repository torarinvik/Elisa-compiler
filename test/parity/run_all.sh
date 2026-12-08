#!/usr/bin/env bash
# Run the Stage1 parity gate with a pinned Stage0 oracle.
# ELISA_CORE defaults to the adjacent Elisa-core checkout.
set -uo pipefail

# SELF-INVOCATION: `run_all.sh --exec-one <resultdir> <name> <cmd...>` runs ONE check and
# records its outcome. This exists because the worker pool below is xargs, which cannot call
# a bash function — so the script re-enters itself per check. Each worker writes its own
# result file, so nothing is shared and no output interleaves.
# ---------------------------------------------------------------- RESULT CACHE
# A check whose INPUTS have not changed cannot have changed its answer, and most gate
# invocations during iteration re-verify a product identical to the last green run. The
# cache key covers everything a check can read: its command, the stage1 product, the stage0
# oracle, the runtime object, shared generated helpers, and a content/mode walk of test/,
# scripts/, src/, tools/, and the compiler source inputs used by direct Go tests.
#
# By default a failure re-runs every time: the common painful case is re-running the full
# gate after fixing one red check, and with this cache that run re-executes exactly the
# previously-failing checks and green-stamps the rest from cache. A cached row is printed as
# "ok  (cached)" so a stamped run is never mistaken for a measured one.
# A failure is recorded too, with its full log (<name>.fail, <name>.fail.log). ELISA_GATE_RESUME=1
# replays a failure whose key is unchanged instead of re-running it, for resuming an
# interrupted gate whose known failures are slow; such a row reads "FAIL (cached failure)".
# A replayed failure stays a failure, so resuming can shorten a red gate but never make it
# green; a flaky failure needs a run without it. ELISA_GATE_NO_CACHE=1 bypasses both; the
# cache lives in build/ and is ignored.
gate_cache_key() {
  # $1 = check name, $2 = repo root, remaining arguments = exact command. Portable SHA-256 via python.
  #
  # Shared artifacts are keyed by CONTENT HASH, not mtime: several checks rebuild
  # the runtime object mid-gate with byte-identical output, and an mtime key then
  # rotates under every entry written earlier in the same run — the first full-gate
  # cache produced ZERO hits on its own immediate re-run because of exactly that.
  # The parent computes the combined hash once per gate (ELISA_GATE_BINS_HASH);
  # a standalone exec-one without it falls back to hashing the binaries itself.
  local check_name="$1" root="$2"; shift 2
  local script="$1"
  python3 "$root/test/parity/shared/gate_runner/gate_cache_key.py" "$check_name" "$root" "$@"
}

if [[ "${1:-}" == "--exec-one" ]]; then
  shift
  _rd="$1"; shift
  _name="$1"; shift
  _log="$_rd/$$.log"
  _root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
  _cachedir="$_root/build/.gate-cache"
  _key=""
  if [[ "${ELISA_GATE_NO_CACHE:-0}" != 1 ]]; then
    _key="$(gate_cache_key "$_name" "$_root" "$@" 2>/dev/null)" || _key=""
  fi
  # Log capture is also the evidence source for the SKIP census below. A green
  # stamp cannot satisfy that request because it has no current invocation log.
  if [[ -n "${ELISA_GATE_LOG_DIR:-}" ]]; then
    _key=""
  fi
  _cachefile=""
  if [[ -n "$_key" ]]; then
    _cachefile="$_cachedir/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_')"
    if [[ -f "$_cachefile" ]] && [[ "$(<"$_cachefile")" == "$_key" ]]; then
      printf 'ok\t0\t%s\n' "$_name" > "$_rd/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').result"
      printf '  %-4s %4ds  %s (cached)\n' "ok" 0 "$_name"
      exit 0
    fi
    if [[ "${ELISA_GATE_RESUME:-0}" == 1 && -f "$_cachefile.fail" ]] &&
       [[ "$(head -1 "$_cachefile.fail")" == "$_key" ]]; then
      # 0 s, like a cached pass: the timings table keeps the last measured time.
      { printf 'FAIL\t0\t%s\n' "$_name"
        tail -n +3 "$_cachefile.fail"
        printf '       (cached failure, not re-run: ELISA_GATE_RESUME=1; log %s)\n' "$_cachefile.fail.log"
      } > "$_rd/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').result"
      cp "$_cachefile.fail.log" "$_rd/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').log" 2>/dev/null || true
      printf '  %-4s %4ds  %s (cached failure)\n' "FAIL" 0 "$_name"
      exit 0
    fi
  fi
  _t0=$SECONDS
  # The gen3 fixpoint is three SERIAL self-compiles and the gate's critical path; every other
  # check is bulk. Run the bulk at lower priority so the chain is never starved by 300 siblings
  # (measured: gen3 206-354 s idle, 1167-1252 s inside the gate). ELISA_GATE_NICE=0 disables.
  _command=(bash "$@")
  if [[ "$_name" != self_host_gen3_smoke.sh ]]; then
    _command=(nice -n "${ELISA_GATE_NICE:-10}" "${_command[@]}")
  fi
  if "${_command[@]}" >"$_log" 2>&1; then _st=ok; else _st=FAIL; fi
  _el=$((SECONDS - _t0))
  _result="$_rd/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').result"
  { printf '%s\t%s\t%s\n' "$_st" "$_el" "$_name"
    [[ "$_st" == FAIL ]] && tail -3 "$_log" | sed 's/^/       /'
  } > "$_result"
  # The whole log of a failing check, kept in build/gate-failures with the result row.
  [[ "$_st" == FAIL ]] && cp "$_log" "${_result%.result}.log"
  if [[ "$_st" == ok && -n "$_cachefile" ]]; then
    mkdir -p "$_cachedir" && printf '%s' "$_key" > "$_cachefile"
    rm -f "$_cachefile.fail" "$_cachefile.fail.log"
  elif [[ -n "$_cachefile" ]]; then
    # Key, then the result row and its tail, so a replay prints what the run printed.
    rm -f "$_cachefile"
    mkdir -p "$_cachedir" && cp "$_log" "$_cachefile.fail.log" &&
      { printf '%s\n' "$_key"; cat "$_result"; } > "$_cachefile.fail"
  fi
  # Live progress. One short printf per check is written atomically, so concurrent workers
  # do not interleave mid-line.
  printf '  %-4s %4ds  %s\n' "$_st" "$_el" "$_name"
  # ELISA_GATE_LOG_DIR keeps EVERY check's full log (pass or fail). A green row whose log
  # says SKIP is the silent-skip shape (harness-path-rot note); the census below needs it.
  if [[ -n "${ELISA_GATE_LOG_DIR:-}" ]]; then
    mkdir -p "$ELISA_GATE_LOG_DIR" && mv "$_log" "$ELISA_GATE_LOG_DIR/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').log"
  else
    rm -f "$_log"
  fi
  exit 0
fi

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO_ROOT/scripts/platform.sh"
# The Stage0 tree is ELISA_CORE, else the checkout that holds ELISACORE_BIN
# (<core>/compiler/bin/elisac), else the Elisa-core checkout beside this repository.
if [[ -z "${ELISA_CORE:-}" && -n "${ELISACORE_BIN:-}" && -x "$ELISACORE_BIN" ]]; then
    ELISA_CORE="$(cd -- "$(dirname -- "$ELISACORE_BIN")/../.." && pwd)"
fi
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
STAGE1_BIN="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
# ELISA_GATE_PRODUCT_PHASE=before runs only the checks that never run the Stage1 product
# (`# gate-product: none`, see gate_profiles.sh) while test/parity/fast_check.sh rebuilds it:
# the product is not checked or prebuilt, and its path names nothing, so a check that does
# run it fails instead of testing the product being replaced. `after` runs the other checks.
GATE_PRODUCT_PHASE="${ELISA_GATE_PRODUCT_PHASE:-}"
if [[ "$GATE_PRODUCT_PHASE" == before ]]; then
  STAGE1_BIN="$REPO_ROOT/build/stage1-product-is-being-rebuilt/elisac-stage1"
else
  bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1_BIN" || exit $?
fi
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}"
export ELISA_STAGE1_BIN="$STAGE1_BIN" ELISA_RUNTIME_OBJ="$RUNTIME_OBJ"
# Gate fixtures are short-lived and often have distinct include roots. Do not
# leave an automatic retained Stage0 server holding each fixture's analysis.
export ELISACORE_RETAINED_SERVER="${ELISACORE_RETAINED_SERVER-}"
# Each oracle check expects a complete result from one invocation. Checks
# that exercise continuation can still enable it for their own commands.
export ELISACORE_ANALYSIS_BOOTSTRAP=0

[[ -x "$STAGE1_BIN" || "$GATE_PRODUCT_PHASE" == before ]] || {
  echo "error: stage1 product missing at $STAGE1_BIN (run scripts/elisac_stage1.sh --seed)" >&2
  exit 2
}
[[ -f "$RUNTIME_OBJ" ]] || {
  echo "error: stage1 runtime object missing at $RUNTIME_OBJ (run scripts/build_runtime_object.sh)" >&2
  exit 2
}

# Build every SHARED artifact ONCE, here, and export its path so the checks reuse it.
#
# Each of these has a fixed output path and no freshness guard, so every check that wanted
# one REBUILT it: measured on an idle machine, stage0 costs 1.4s and 81 gate checks rebuilt
# it (Go relinks even on a warm cache), and easm_project_driver costs 5.4s across 20 — about
# four minutes of the run spent recomputing identical bytes. It is also what made the suite
# unparallelisable: concurrent checks raced on the same output paths.
#
# Freshness is PRESERVED, not traded away: each is still built from current sources on every
# gate run, just once instead of once per check. (parse_report measures at 0.1s and is
# cached here only for the race, not the time — an earlier 56.7s reading for it was pure
# contention with a gate running in parallel, and re-measuring idle corrected it.)
export ELISACORE_BIN="${ELISACORE_BIN:-$ELISA_CORE/compiler/bin/elisac}"
# If the caller already routed the oracle through tools/s0cache, the REAL binary is in
# ELISA_S0_REAL — build that, never the wrapper's path (a `go build -o` onto the wrapper
# replaced it with stage0 once, silently disabling the cache for a whole gate).
S0_BUILD_TARGET="${ELISA_S0_REAL:-$ELISACORE_BIN}"
if [[ -z "${ELISA_GATE_PREBUILT:-}" ]]; then
  echo "prebuilding shared artifacts (stage0, parse_report, easm driver)…" >&2
  export ELISA_STAGE0_SOURCE_ROOT="${ELISA_STAGE0_SOURCE_ROOT:-$ELISA_CORE/compiler}"
  # Rebuilding an already-current oracle can change its binary identity, which
  # invalidates the Stage1 product seeded from it. Keep the verified artifact.
  if ! bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$S0_BUILD_TARGET"; then
    env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 \
      ELISA_CORE="$ELISA_CORE" ELISA_REBUILD_PROFILE="${ELISA_REBUILD_PROFILE:-0}" \
      bash "$REPO_ROOT/test/parity/shared/compiler_rebuild_timeout.sh" --stage0-root "$ELISA_CORE/compiler" \
      python3 "$REPO_ROOT/scripts/stage1_build_support/stage0_provenance.py" build --root "$ELISA_CORE/compiler" --binary "$S0_BUILD_TARGET" || {
      echo "error: could not build stage0 with current provenance" >&2; exit 2; }
  fi
  if [[ "$GATE_PRODUCT_PHASE" == before ]]; then
    export ELISA_GATE_PREBUILT=1
  fi
fi
if [[ -z "${ELISA_GATE_PREBUILT:-}" ]]; then
  # The three builds below are independent single-process compiles. The easm driver and
  # emit_native are Stage0 compiles of programs that include compiler sources, and each needs
  # several gigabytes, so they run at the same time only when free memory allows the gate a
  # pool of 8 or more; a workstation builds them one after the other. Each builder publishes
  # atomically, so a check that finds an artifact missing builds it itself.
  source "$REPO_ROOT/test/parity/shared/gate_runner/gate_memory_jobs.sh"
  build_easm_driver() { REPO_ROOT="$REPO_ROOT" bash "$REPO_ROOT/test/parity/shared/build_easm_project_driver.sh" >/dev/null 2>&1; }
  build_emit_native() { REPO_ROOT="$REPO_ROOT" bash "$REPO_ROOT/test/parity/shared/build_emit_native.sh" >/dev/null 2>&1; }
  if (( $(gate_jobs_by_memory) >= 8 )); then
    build_easm_driver & easm_driver_build=$!
    build_emit_native & emit_native_build=$!
  else
    build_easm_driver; build_emit_native
    easm_driver_build="" emit_native_build=""
  fi
  # The shared reporter is a STAGE1 artifact; using stage0 here would make every semantic
  # check below test the oracle instead of the product. build_parse_report.sh owns the same
  # freshness/atomic-publish logic used by the workers, so priming it here keeps the checks
  # race-free without silently replacing stage1 with stage0.
  parse_report_status=0
  (
    export REPO_ROOT ELISA_STAGE1_BIN="$STAGE1_BIN" ELISA_RUNTIME_OBJ="$RUNTIME_OBJ"
    source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
  ) || parse_report_status=$?
  [[ -n "$easm_driver_build" ]] && { wait "$easm_driver_build" "$emit_native_build" || true; }
  if [[ "$parse_report_status" -ne 0 ]]; then
    echo "error: could not prebuild stage1 parse_report — workers would each rebuild it and race" >&2
    exit 2
  fi
  export ELISA_GATE_PREBUILT=1
fi
# The stage0 ORACLE is memoised (tools/s0cache): an unchanged question gets its stored answer,
# so a stage1-only change re-runs stage1 but not the hundreds of stage0 report emissions and
# .neg rejections. Keyed on the real binary + expanded source + args; ELISA_S0_CACHE=0 disables.
# A caller that already routed the oracle through the cache names the wrapper in ELISACORE_BIN;
# ELISA_S0_REAL set beside the real binary does not, so it does not turn the cache off.
if [[ "${ELISA_S0_CACHE:-1}" != 0 && "$(basename -- "$ELISACORE_BIN")" != s0cache ]]; then
  export ELISA_S0_REAL="$ELISACORE_BIN"
  export ELISACORE_BIN="$REPO_ROOT/tools/s0cache"
  export ELISA_S0_CACHE_STATS="${ELISA_S0_CACHE_STATS:-$(mktemp)}"
fi

# How many checks run at once. The box has 10 logical / 4 performance cores and every check
# spawns compilers, so oversubscribing loses more to contention than it gains — measured
# serial total was 1398s against a 23:18 wall, i.e. already ~83% busy on one core's worth of
# scheduling. Override with ELISA_GATE_JOBS=1 to get the old serial behaviour when debugging
# a check that is sensitive to load.
#
# MEMORY, not cores, is the binding constraint. A stage1 compile peaks in the GBs (the seed
# guard's ceiling is 4 GB), so six at once wants more RAM than this box has once a browser
# and two editors are resident. When it does not get it the host swaps, and the checks that
# time programs DO NOT FAIL HONESTLY: backend_native_smoke reported trivial programs as
# "runaway loop?" — including ones where the STAGE0 binary was the one that expired — and
# the adversarial oracle reported acceptance gaps for programs both compilers accept. Both
# now retry a timeout before believing it, but the cheaper fix is not to oversubscribe:
# scale the pool by FREE memory, so a busy desktop runs a narrower, honest gate instead of a
# wide, flaky one. ELISA_GATE_JOBS still overrides for a machine known to be quiet.
source "$REPO_ROOT/test/parity/shared/gate_runner/gate_memory_jobs.sh"
GATE_JOBS="${ELISA_GATE_JOBS:-$(gate_jobs_by_memory)}"
# Inner fan-out per worker: the pool already fills the host, so a check that runs its own
# programs in parallel gets its share of the host (host width / pool, at least 2), never the
# whole core count: nested `xargs -P nproc` under a wide pool puts several times more
# runnable processes on the host than it has cores. A long check is split into shards
# (SHARDS below) rather than given more processes, so it spreads over the pool instead of
# crowding it.
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
_host_w="$(elisa_host_jobs)"
_fair=$(( (_host_w + GATE_JOBS - 1) / GATE_JOBS )); (( _fair < 2 )) && _fair=2
export ELISA_JOBS="${ELISA_JOBS:-$_fair}"
# Stage0 is a Go program whose worker pools follow GOMAXPROCS, which defaults to every core;
# each check's compilers get the same share as its harness.
export GOMAXPROCS="${GOMAXPROCS:-$ELISA_JOBS}"
# Stage0 splits object emission over as many workers as GOMAXPROCS unless told a count, and
# the Stage0 answer cache (tools/s0cache) keeps an object only for a count it is told. One
# fixed count lets an unchanged program's object be served from the cache in the next run.
export ELISACORE_CODEGEN_JOBS="${ELISACORE_CODEGEN_JOBS:-2}"

# The tree content hash is taken ONCE here, pre-dispatch, on a quiesced tree — checks that
# create and delete scratch files inside test/ mid-run otherwise make every
# per-check walk observe a different transient state, and no key ever matches
# across runs (v6: 0 cache hits on a byte-identical tree).
if _tree_hash="$(python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_tree_hash.py" "$REPO_ROOT")"; then
  export ELISA_GATE_TREE_HASH="$_tree_hash"
else
  # A tree we cannot fully fingerprint must never produce cache hits. Keep the
  # parity checks running and bypass their result cache instead of trusting a
  # partial identity.
  echo "result cache off for this run: the tree has an input gate_tree_hash.py cannot fingerprint" >&2
  export ELISA_GATE_NO_CACHE=1
  unset ELISA_GATE_TREE_HASH
fi

# One content hash of the selected product binaries and shared helpers for the whole run.
if ! ELISA_GATE_BINS_HASH="$(python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_bins_hash.py" "$REPO_ROOT")"; then
  echo "result cache off for this run: a product or shared helper named in gate_bins_hash.py is missing" >&2
  export ELISA_GATE_NO_CACHE=1
fi
export ELISA_GATE_BINS_HASH

# Hash the external execution environment, tool binaries and their direct shared
# libraries once for the worker pool. If any selected input cannot be inspected,
# disable result caching for this run instead of accepting an incomplete key.
if [[ "${ELISA_GATE_NO_CACHE:-0}" != 1 ]]; then
  if _toolchain_hash="$(python3 "$REPO_ROOT/scripts/host_environment/gate_toolchain_fingerprint.py" 2>/dev/null)" \
      && [[ "$_toolchain_hash" =~ ^[0-9a-f]{64}$ ]]; then
    export ELISA_GATE_TOOLCHAIN_HASH="$_toolchain_hash"
  else
    echo "result cache off for this run: the toolchain fingerprint failed" >&2
    export ELISA_GATE_NO_CACHE=1
    unset ELISA_GATE_TOOLCHAIN_HASH
  fi
fi

# ---------------------------------------------------------------- PROFILES
# `--profile NAME` runs a targeted subset of the checks; gate_profiles.sh lists the profiles
# and what each one leaves out.
GATE_PROFILE="${ELISA_GATE_PROFILE:-full}"
if [[ "${1:-}" == "--profile" ]]; then GATE_PROFILE="$2"; shift 2; fi
source "$REPO_ROOT/test/parity/shared/gate_runner/gate_profiles.sh"

pass=0
fail=0
failed_names=()
# Per-check wall time, so the next person optimising this has a PROFILE instead of a guess.
# Printed as a sorted table at the end; set ELISA_GATE_QUIET=1 to suppress.
timings_file="$(mktemp)"

run_one() {
  local name="$1"; shift
  local started=$SECONDS
  if bash "$@" >/tmp/stage1_gate.$$.log 2>&1; then
    printf '  ok   %s\n' "$name"
    pass=$((pass + 1))
  else
    printf '  FAIL %s\n' "$name"
    tail -3 /tmp/stage1_gate.$$.log | sed 's/^/       /'
    fail=$((fail + 1))
    failed_names+=("$name")
  fi
  printf '%s\t%s\n' "$((SECONDS - started))" "$name" >> "$timings_file"
}

# Every check, as NUL-delimited (name, command…) records. The repo path contains spaces, so
# these are built and consumed with -0 throughout; word-splitting a joined string here is
# what silently yielded an EMPTY corpus elsewhere in this suite.
#
# ORDERED LONGEST-FIRST. With a fixed pool, starting the long poles last leaves workers idle
# at the tail, so gate_dispatch.py starts the checks in order of their last measured time
# (build/gate-timings.tsv, else the committed gate_timings.tsv). HEAVY_FIRST is the order for
# checks that were never measured: the known long poles first, everything else after them.
resultdir="$(mktemp -d)"

HEAVY_FIRST=(
  "$REPO_ROOT/test/parity/self_host_gen3_smoke.sh"
  "$REPO_ROOT/test/parity/driver_and_tooling/whole_program_oracles/driver_acceptance_smoke.sh"
  "$REPO_ROOT/test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh"
  "$REPO_ROOT/test/parity/semantic_analysis/name_resolution_and_scopes/resolve_smoke.sh"
  "$REPO_ROOT/test/parity/semantic_analysis/name_resolution_and_scopes/check_self_hostable.sh"
  "$REPO_ROOT/test/parity/lexer_and_parser/syntax_parity/malformed_input_smoke.sh"
  "$REPO_ROOT/test/parity/driver_and_tooling/whole_program_oracles/cli_includes_smoke.sh"
  "$REPO_ROOT/test/parity/stage1_build_and_bootstrap/compile_time_smoke.sh"
  "$REPO_ROOT/test/parity/driver_and_tooling/whole_program_oracles/adversarial_differential_smoke.sh"
  "$REPO_ROOT/test/parity/backend_native_smoke.sh"
  "$REPO_ROOT/test/parity/backend_and_llvm/packed_stores/packed_sparse_word_bounds_smoke.sh"
  "$REPO_ROOT/test/parity/backend_and_llvm/packed_stores/packed_dense_word_bounds_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/memory_safety_checks/arena_alloc_size_overflow_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/memory_safety_checks/arena_runtime_lifecycle_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/memory_safety_checks/arena_cache_concurrency_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/memory_safety_checks/fixed_buffer_safety_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/memory_safety_checks/runtime_string_allocation_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/memory_safety_checks/runtime_string_view_safety_smoke.sh"
  "$REPO_ROOT/test/parity/regions_and_memory/view_lifetimes/sview_representation_safety_smoke.sh"
  "$REPO_ROOT/test/parity/backend_and_llvm/values_and_layout/named_tuple_darray_smoke.sh"
  "$REPO_ROOT/test/parity/regions_and_memory/view_lifetimes/sview_relocation_smoke.sh"
  "$REPO_ROOT/test/parity/regions_and_memory/view_lifetimes/destroyed_view_lifetime_smoke.sh"
  "$REPO_ROOT/test/parity/regions_and_memory/view_lifetimes/region_pool_release_lifetime_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/collections/json_opaque_dom_smoke.sh"
  "$REPO_ROOT/test/parity/backend_and_llvm/declines_and_verification/no_partial_backend_output_smoke.sh"
  "$REPO_ROOT/test/parity/backend_and_llvm/native_backend_cases/partitioned_emit_smoke.sh"
  "$REPO_ROOT/test/parity/shared/gate_runner/gate_cache_key_smoke.sh"
  "$REPO_ROOT/test/parity/stage1_build_and_bootstrap/s0cache_output_failure_smoke.sh"
  "$REPO_ROOT/test/parity/runtime_library/collections/dict_index_optional_type_smoke.sh"
  "$REPO_ROOT/test/parity/control_flow_and_patterns/loops_and_comprehensions/loop_smoke.sh"
  "$REPO_ROOT/test/parity/backend_and_llvm/extern_abi/extern_view_abi_smoke.sh"
  "$REPO_ROOT/test/parity/semantic_analysis/name_resolution_and_scopes/scope_binding_smoke.sh"
  "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/semantic_internal_diff.sh"
)

# The named checks keep their descriptive labels; the glob keeps basenames, exactly as before.
# available_checks counts every check, in the profile or not, for the profile's header line.
declare -a JOB_NAMES JOB_CMDS
available_checks=0
push() {
  available_checks=$((available_checks + 1))
  in_profile "$1" || return 0
  in_product_phase "${@:2}" || return 0
  JOB_NAMES+=("$1"); shift; JOB_CMDS+=("$(printf '%s\037' "$@")")
}

# SHARDS. A smoke that sweeps many independent programs declares `# gate-shards: N` and picks
# its share through ELISA_GATE_SHARD (regression_sweep in test/repro/regression_programs.sh).
# It runs as N checks, `NAME [K/N]`, so one long sweep no longer holds a single pool slot for
# the whole gate: the N shards spread over the pool and each is cached on its own.
# A wide pool splits each sweep further, N times GATE_JOBS / 8, so a many-core host still has
# more shards than workers. ELISA_GATE_SHARD_SCALE sets that factor; ELISA_GATE_NO_SHARDS=1
# runs every sweep whole. A sweep of a few items caps the split, `# gate-shards: N, at most M`,
# so a wide pool does not deal it into shards that hold nothing. ELISA_GATE_SWEEP_SAMPLE=K runs
# one shard of each sweep, number K modulo its shard count plus one, split over the pool's
# workers: test/parity/fast_check.sh raises K on every run, so a run checks a share of each
# sweep and successive runs cover the rest.
shard_scale="${ELISA_GATE_SHARD_SCALE:-$(( GATE_JOBS / 8 ))}"
(( shard_scale < 1 )) && shard_scale=1
# push_sweep NAME SCRIPT: one check, or its shards when SCRIPT declares `# gate-shards: N`.
push_sweep() {
  local name="$1" script="$2" shard_count shard_limit shard_number
  shard_count="$(sed -n -E 's/^# gate-shards: ([0-9]+).*/\1/p' "$script" | head -1)"
  if [[ -z "$shard_count" || "$shard_count" -le 1 || "${ELISA_GATE_NO_SHARDS:-0}" == 1 ]]; then
    push "$name" "$script"
    return 0
  fi
  shard_count=$((shard_count * shard_scale))
  shard_limit="$(sed -n -E 's/^# gate-shards: [0-9]+, at most ([0-9]+).*/\1/p' "$script" | head -1)"
  [[ -n "$shard_limit" ]] && (( shard_count > shard_limit )) && shard_count="$shard_limit"
  if [[ -n "${ELISA_GATE_SWEEP_SAMPLE:-}" ]]; then
    # Every sweep deals its items out by index, so shard K of N holds what shards K, K+N,
    # K+2N... of N times SPLIT hold together. The sample runs as SPLIT of those, one per pool
    # worker, so the pool shares it instead of one worker going through it alone.
    local split="${GATE_JOBS:-1}" part
    [[ -n "$shard_limit" ]] && (( shard_count * split > shard_limit )) && split=$((shard_limit / shard_count))
    (( split < 1 )) && split=1
    shard_number=$((ELISA_GATE_SWEEP_SAMPLE % shard_count + 1))
    for ((part = 0; part < split; part++)); do
      push "$name [$((shard_number + part * shard_count))/$((shard_count * split))]" \
        "$REPO_ROOT/test/parity/shared/gate_runner/run_shard.sh" \
        "$((shard_number + part * shard_count))/$((shard_count * split))" "$script"
    done
    return 0
  fi
  for ((shard_number = 1; shard_number <= shard_count; shard_number++)); do
    push "$name [$shard_number/$shard_count]" \
      "$REPO_ROOT/test/parity/shared/gate_runner/run_shard.sh" "$shard_number/$shard_count" "$script"
  done
}
push_smoke() { push_sweep "$(basename "$1")" "$1"; }

push_sweep "behavioural differential corpus (ratchet)" "$REPO_ROOT/test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh"
# The file COUNT used to be in this label and rotted every time the frontend was split into
# more part files; what the check actually asserts is the zero, so only the zero is named.
push "self-hostable (0 unresolved across the frontend)" "$REPO_ROOT/test/parity/semantic_analysis/name_resolution_and_scopes/check_self_hostable.sh"
# The heavy smokes go in FIRST (see HEAVY_FIRST): a short named check ahead of them occupies
# a pool slot that a long pole needs at t=0.
for h in "${HEAVY_FIRST[@]}"; do
  [[ "$h" == *_smoke.sh && -f "$h" ]] && push_smoke "$h"
done
push "runtime drift guard (elisacore_std in sync)" "$REPO_ROOT/scripts/check_runtime_drift.sh"
push "seeded stress (module-private state, both compilers, executed)" "$REPO_ROOT/test/stress/run_stress.sh"
push "lexer parity (stage1 == stage0)" "$REPO_ROOT/test/parity/lexer_and_parser/lexer/run_parity.sh"
# The checks below that run stage0's `go test` suites to get their oracle each write it into
# a folder of their own (mktemp), and Go's build cache is safe to share, so they run on the
# pool beside everything else.
push "parser acceptance parity (stage1 == stage0)" "$REPO_ROOT/test/parity/lexer_and_parser/syntax_parity/parser_acceptance_diff.sh"
push "semantic acceptance parity (stage1 == stage0)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/semantic_acceptance_diff.sh"
push_sweep "diagnostics message parity (stage1 covers stage0)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/diagnostics_diff.sh"
push "internal-suite differential (ratchet)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/semantic_internal_diff.sh"
push "parse-error message parity (ratchet)" "$REPO_ROOT/test/parity/lexer_and_parser/syntax_parity/parse_error_message_diff.sh"
# Each area folder of test/fixtures/diagnostics carries its own diagnostic_counts.baseline.tsv.
push "diagnostic breadth baseline" "$REPO_ROOT/test/breadth/run.sh" --folder-baselines "$REPO_ROOT"/test/fixtures/diagnostics/*/
push "diagnostic line parity (ratchet)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/diagnostic_line_parity.sh"

# Smokes live in area folders below test/parity; listed by file name, which names each check.
parity_smokes=()
while IFS= read -r smoke; do parity_smokes+=("$smoke"); done < <(find "$REPO_ROOT/test/parity" -type f -name '*_smoke.sh' | awk -F/ '{ print $NF "\t" $0 }' | sort | cut -f2-)
for smoke in "${parity_smokes[@]}"; do
  skip=""
  for h in "${HEAVY_FIRST[@]}"; do [[ "$smoke" == "$h" ]] && skip=1; done
  [[ -n "$skip" ]] && continue
  push_smoke "$smoke"
done

# Every check is one pool job; none waits on another.
total_checks=${#JOB_NAMES[@]}
if [[ "$GATE_PROFILE" == full ]]; then
  echo "stage1 parity gate — ${total_checks} checks, ${GATE_JOBS} at a time:"
else
  echo "stage1 parity gate [PROFILE: $GATE_PROFILE] — ${total_checks} of ${available_checks} checks, ${GATE_JOBS} at a time:"
fi
if [[ ${#SLOW_SKIPPED[@]} -gt 0 ]]; then
  echo "  SKIPPING ${#SLOW_SKIPPED[@]} checks measured over ${GATE_MAX_SECONDS}s (run --profile full before committing):"
  printf '%s\n' "${SLOW_SKIPPED[@]}" | sort -rn | sed 's/^/   /'
fi

# One NUL-delimited record per check: resultdir, name, then the command words. Records are
# separated by a DOUBLE NUL. Built with -0 throughout because the repo path contains spaces.
: > "$resultdir/cmdlist"
for i in "${!JOB_NAMES[@]}"; do
  {
    printf '%s\0%s\0' "$resultdir" "${JOB_NAMES[$i]}"
    printf '%s' "${JOB_CMDS[$i]}" | tr '\037' '\0'
    printf '\0'
  } >> "$resultdir/cmdlist"
done

# Dispatch. Each worker re-enters this script in --exec-one mode and writes its own result
# file, so no two workers share state or interleave output.
# macOS system Python can add LIBRARY_PATH and SDKROOT while starting up. Preserve
# the caller's actual values so workers see the same linker environment as the
# freshness check above, even when ELISA_TOOL_PYTHON resolves to system Python.
export ELISA_GATE_DISPATCH_LIBRARY_PATH_SET="${LIBRARY_PATH+x}"
export ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE="${LIBRARY_PATH-}"
export ELISA_GATE_DISPATCH_SDKROOT_SET="${SDKROOT+x}"
export ELISA_GATE_DISPATCH_SDKROOT_VALUE="${SDKROOT-}"
dispatch_status=0
# Stage0 lets its heap grow many times past its live data to spend less time collecting, which
# suits one large compile but not dozens at once. A soft limit of 4 GiB per Stage0 process
# halves the peak of a large check's compiles for about a tenth more CPU, so more checks fit in
# memory. A GOMEMLIMIT already set wins.
export GOMEMLIMIT="${GOMEMLIMIT:-4GiB}"
# Measured now, after the prebuilds above have exited: the checks' memory budget.
GATE_MEMORY_KB="$(gate_memory_budget_kb)"
"$ELISA_TOOL_PYTHON" "$REPO_ROOT/test/parity/shared/gate_runner/gate_dispatch.py" "$resultdir" "$REPO_ROOT" "$GATE_JOBS" $GATE_MEMORY_KB || dispatch_status=$?
unset ELISA_GATE_DISPATCH_LIBRARY_PATH_SET ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE
unset ELISA_GATE_DISPATCH_SDKROOT_SET ELISA_GATE_DISPATCH_SDKROOT_VALUE

for f in "$resultdir"/*.result; do
  [[ -f "$f" ]] || continue
  st="$(head -1 "$f" | cut -f1)"
  el="$(head -1 "$f" | cut -f2)"
  nm="$(head -1 "$f" | cut -f3-)"
  [[ "$st" == FAIL ]] && { printf '  FAIL %s\n' "$nm"; tail -n +2 "$f"; }
  printf '%s\t%s\n' "$el" "$nm" >> "$timings_file"
  if [[ "$st" == ok ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); failed_names+=("$nm"); fi
done
recorded_checks=$((pass + fail))
if [[ "$dispatch_status" -ne 0 || "$recorded_checks" -ne "$total_checks" ]]; then
  echo "parity dispatch incomplete: recorded $recorded_checks of $total_checks checks (dispatcher exit $dispatch_status)" >&2
  fail=$((fail + 1))
  failed_names+=("parity dispatch completeness")
fi
# Preserve failing results beyond the lifetime of the temporary directory.
if [[ $fail -ne 0 ]]; then
  failure_dir="${ELISA_GATE_FAILURE_DIR:-$REPO_ROOT/build/gate-failures}"
  rm -rf "$failure_dir"; mkdir -p "$failure_dir"
  for r in "$resultdir"/*.result; do
    [[ -e "$r" ]] || continue
    head -1 "$r" | grep -q '^FAIL' || continue
    { cat "$r"; [[ -f "${r%.result}.log" ]] && { echo "--- full log"; cat "${r%.result}.log"; }; } \
      > "$failure_dir/$(basename "$r" .result).log"
  done
  echo "failing check logs: $failure_dir"
fi
rm -rf "$resultdir"
if [[ -n "${ELISA_GATE_LOG_DIR:-}" && -d "$ELISA_GATE_LOG_DIR" ]]; then
  # Passing checks whose output admits to skipping work: green, but not measured.
  skipped_logs="$(grep -l -E '(^|[^A-Za-z_])SKIP([^A-Za-z_]|$)' "$ELISA_GATE_LOG_DIR"/*.log 2>/dev/null || true)"
  if [[ -n "$skipped_logs" ]]; then
    echo "checks whose log mentions SKIP ($(printf '%s\n' "$skipped_logs" | wc -l | tr -d ' ')), logs in $ELISA_GATE_LOG_DIR:"
    printf '%s\n' "$skipped_logs" | while IFS= read -r l; do
      printf '  %s: %s\n' "$(basename "$l" .log)" "$(grep -m1 -E '(^|[^A-Za-z_])SKIP([^A-Za-z_]|$)' "$l" | cut -c1-110)"
    done
  fi
fi

rm -f /tmp/stage1_gate.$$.log
# Remember what every check MEASURED this run, for `--profile quick`. A cached check reports
# 0 s; that is not a measurement, so it keeps its previous time.
mkdir -p "$(dirname "$GATE_TIMINGS_LIVE")"
python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_timings.py" "$GATE_TIMINGS_LIVE" "$timings_file"
if [[ -n "$GATE_SKIP_TIMINGS" ]]; then
  python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_timings.py" "$GATE_SKIP_TIMINGS" "$timings_file"
fi
if [[ -z "${ELISA_GATE_QUIET:-}" ]]; then
  echo "----------------------------------------"
  echo "slowest checks (seconds):"
  sort -rn "$timings_file" | head -12 | awk -F'\t' '{printf "  %5ds  %s\n", $1, $2}'
  printf '  %5ds  TOTAL\n' "$(awk -F'\t' '{t+=$1} END{print t}' "$timings_file")"
fi
rm -f "$timings_file"
if [[ -n "${ELISA_S0_CACHE_STATS:-}" && -f "$ELISA_S0_CACHE_STATS" ]]; then
  # Aggregate by KIND (the stats file is `kind<TAB>mode<TAB>why`, so counting whole lines
  # printed one bucket per mode and read as gibberish). The per-mode census stays in the file.
  echo "stage0 oracle cache: $(awk -F'\t' '{n[$1]++} END{for (k in n) printf "%s=%s ", k, n[k]}' "$ELISA_S0_CACHE_STATS")"
  echo "  by mode: $(awk -F'\t' '$1!="bypass"{n[$1"/"$2]++} END{for (k in n) printf "%s=%s ", k, n[k]}' "$ELISA_S0_CACHE_STATS")"
  rm -f "$ELISA_S0_CACHE_STATS"
fi
echo "----------------------------------------"
if [[ $fail -eq 0 ]]; then
  if [[ "$GATE_PROFILE" == full ]]; then
    echo "stage1 parity gate OK: $pass checks passed"
  else
    echo "stage1 parity gate [$GATE_PROFILE] OK: $pass checks passed — PARTIAL, not a commit gate"
    case "$GATE_PROFILE" in
      quick)
        echo "  NOT covered: the ${#SLOW_SKIPPED[@]} slow checks listed at the top (among them" >&2
        echo "  usually the differential corpus and driver acceptance). Run --profile full" >&2
        echo "  before committing." >&2 ;;
      fast|parser|semantic|emit|easm)
        echo "  NOT covered by this profile: the differential corpus and driver acceptance" >&2
        echo "  (the only checks that compare COMPUTED ANSWERS) and the gen3 fixpoint." >&2
        echo "  Run --profile full before committing." >&2 ;;
      backend)
        echo "  NOT covered: the differential corpus, driver acceptance, semantic diffs." >&2
        echo "  Run --profile full before committing." >&2 ;;
      answers)
        echo "  NOT covered: every acceptance and byte-parity oracle." >&2
        echo "  Run --profile full before committing." >&2 ;;
    esac
  fi
  exit 0
fi
echo "stage1 parity gate FAILED: $fail of $((pass + fail)) checks failed:"
printf '  - %s\n' "${failed_names[@]}"
if [[ "${ELISA_GATE_RESUME:-0}" == 1 ]]; then
  echo "  (ELISA_GATE_RESUME=1: rows marked 'cached failure' were replayed, not re-run)"
fi
exit 1
