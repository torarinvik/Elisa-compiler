#!/usr/bin/env bash
# The Stage1 parity gate: every check under test/parity, run on a pool of workers against a
# pinned Stage0 oracle. docs/development/README.md describes the profiles and the settings.
#
#   test/parity/run_all.sh [--profile NAME]
#
# ELISA_CORE names the Stage0 checkout; it defaults to the Elisa-core checkout beside this one.
set -uo pipefail

# `run_all.sh --exec-one RESULT_DIR NAME COMMAND...` runs one check and writes its outcome to
# RESULT_DIR. The pool starts every check this way, so each worker has its own result file and
# no output interleaves.
#
# RESULT CACHE. A check whose inputs have not changed cannot change its answer. The key covers
# everything a check can read: its command, the Stage1 product, the Stage0 oracle, the runtime
# object, the shared helpers, and the content of test/, scripts/, src/ and tools/. A check with
# an unchanged key is not run and reads `ok (cached)`. A failure always runs again, unless
# ELISA_GATE_RESUME=1 replays a failure whose key is unchanged, to resume an interrupted gate
# without waiting for its known failures; that row reads `FAIL (cached failure)`, and a replayed
# failure stays a failure. ELISA_GATE_NO_CACHE=1 turns the cache off. It lives in
# build/.gate-cache.
gate_cache_key() {
  # $1 = check name, $2 = repo root, the rest = the exact command. Shared artifacts enter the key
  # by content, not modification time: checks rebuild the runtime object with the same bytes
  # while the gate runs. The parent hashes them once (ELISA_GATE_BINS_HASH).
  local check_name="$1" root="$2"; shift 2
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
  # ELISA_GATE_LOG_DIR asks for every check's log, which a cached result does not have.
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
  # The gen3 fixpoint is three self-compiles in a row and the longest check, so every other
  # check runs at a lower priority. ELISA_GATE_NICE=0 turns that off.
  _command=(bash "$@")
  if [[ "$_name" != self_host_gen3_smoke.sh ]]; then
    _command=(nice -n "${ELISA_GATE_NICE:-10}" "${_command[@]}")
  fi
  if "${_command[@]}" >"$_log" 2>&1; then _st=ok; else _st=FAIL; fi
  # A check that finds a tool missing says SKIP in its last line and succeeds. It has shown
  # nothing, so it is no pass, and it is not remembered as one.
  if [[ "$_st" == ok ]] && grep -v '^[[:space:]]*$' "$_log" | tail -1 | grep -qE '(^|[^A-Za-z_])SKIP([^A-Za-z_]|$)'; then _st=SKIP; fi
  _el=$((SECONDS - _t0))
  _result="$_rd/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').result"
  { printf '%s\t%s\t%s\n' "$_st" "$_el" "$_name"
    [[ "$_st" == FAIL ]] && tail -3 "$_log" | sed 's/^/       /'
    [[ "$_st" == SKIP ]] && grep -v '^[[:space:]]*$' "$_log" | tail -1 | cut -c1-160
  } > "$_result"
  # The whole log of a failing check, kept in build/gate-failures with the result row.
  [[ "$_st" == FAIL ]] && cp "$_log" "${_result%.result}.log"
  if [[ "$_st" == ok && -n "$_cachefile" ]]; then
    mkdir -p "$_cachedir" && printf '%s' "$_key" > "$_cachefile"
    rm -f "$_cachefile.fail" "$_cachefile.fail.log"
  elif [[ "$_st" == SKIP && -n "$_cachefile" ]]; then
    rm -f "$_cachefile" "$_cachefile.fail" "$_cachefile.fail.log"
  elif [[ -n "$_cachefile" ]]; then
    # Key, then the result row and its tail, so a replay prints what the run printed.
    rm -f "$_cachefile"
    mkdir -p "$_cachedir" && cp "$_log" "$_cachefile.fail.log" &&
      { printf '%s\n' "$_key"; cat "$_result"; } > "$_cachefile.fail"
  fi
  # Progress, one short line per check.
  printf '  %-4s %4ds  %s\n' "$_st" "$_el" "$_name"
  # ELISA_GATE_LOG_DIR keeps every check's log, passing or failing. The run lists the passing
  # checks whose log says they skipped work.
  if [[ -n "${ELISA_GATE_LOG_DIR:-}" ]]; then
    mkdir -p "$ELISA_GATE_LOG_DIR" && mv "$_log" "$ELISA_GATE_LOG_DIR/$(printf '%s' "$_name" | tr -c 'A-Za-z0-9_.-' '_').log"
  else
    rm -f "$_log"
  fi
  exit 0
fi

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO_ROOT/scripts/platform.sh"
# The Python module checks build for Python 3.14 and leave themselves out without it. Another
# version with its headers proves the same, so take 3.12 where only that is there.
if [[ -z "${PYTHON_BIN:-}" && ! -x "$ELISA_PYTHON314_BIN" && -x "$ELISA_PYTHON312_BIN" && -x "$ELISA_PYTHON312_CONFIG" ]]; then
  export PYTHON_BIN="$ELISA_PYTHON312_BIN" PYTHON_CONFIG="$ELISA_PYTHON312_CONFIG"
fi
# The Stage0 tree is ELISA_CORE, else the checkout whose sources ELISA_STAGE0_SOURCE_ROOT
# names (<core>/compiler), else the one that holds ELISACORE_BIN (<core>/compiler/bin/elisac),
# else the Elisa-core checkout beside this repository. An installed ELISACORE_BIN lies
# outside any checkout, so a candidate counts only when it holds Stage0's standard library.
is_stage0_tree() { [[ -d "$1/compiler/runtime/elisacore_std" ]]; }
if [[ -z "${ELISA_CORE:-}" && -n "${ELISA_STAGE0_SOURCE_ROOT:-}" ]]; then
    candidate="$(cd -- "$ELISA_STAGE0_SOURCE_ROOT/.." 2>/dev/null && pwd)"
    if is_stage0_tree "$candidate"; then ELISA_CORE="$candidate"; fi
fi
if [[ -z "${ELISA_CORE:-}" && -n "${ELISACORE_BIN:-}" && -x "$ELISACORE_BIN" ]]; then
    candidate="$(cd -- "$(dirname -- "$ELISACORE_BIN")/../.." && pwd)"
    if is_stage0_tree "$candidate"; then ELISA_CORE="$candidate"; fi
fi
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
# The fixtures exercise the Arena type and `in OWNER:` blocks, which user code may not use.
# A check of that refusal clears the setting for its own compiles.
export ELISACORE_STD_INTERNALS="${ELISACORE_STD_INTERNALS-1}"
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
  # Checked once here for every check: the compiles inside the checks skip their own freshness
  # check while the product keeps this modification time (scripts/assert_stage1_fresh.sh), and
  # gate_freshness_close checks it in full again, with its hash, when the checks have ended.
  gate_fresh_stage1="$(cd -- "$(dirname -- "$STAGE1_BIN")" && pwd)/$(basename -- "$STAGE1_BIN")"
  gate_fresh_reference="$(mktemp "${TMPDIR:-/tmp}/elisa-gate-fresh-stage1.XXXXXX")"
  touch -r "$gate_fresh_stage1" "$gate_fresh_reference"
  gate_fresh_hash="$(elisa_sha256 "$gate_fresh_stage1" | cut -d' ' -f1)"
  export ELISA_GATE_FRESH_STAGE1="$gate_fresh_stage1|$gate_fresh_reference"
fi
# Fails the gate when the product it checked at the start is no longer fresh, or was replaced,
# once the checks have ended: their compiles trusted the first check.
gate_freshness_close() {
  [[ -n "${ELISA_GATE_FRESH_STAGE1:-}" ]] || return 0
  local status=0
  if [[ "$(elisa_sha256 "$gate_fresh_stage1" | cut -d' ' -f1)" != "$gate_fresh_hash" ]]; then
    echo "stage1 product was replaced while the checks ran: $gate_fresh_stage1" >&2
    status=1
  fi
  ELISA_GATE_FRESH_STAGE1="" bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$gate_fresh_stage1" || status=1
  rm -f "$gate_fresh_reference"
  return "$status"
}
# The same for Stage0.
gate_stage0_freshness_close() {
  [[ -n "$gate_fresh_stage0" ]] || return 0
  local status=0
  if [[ "$(elisa_sha256 "$gate_fresh_stage0" | cut -d' ' -f1)" != "$gate_fresh_stage0_hash" ]]; then
    echo "stage0 binary was replaced while the checks ran: $gate_fresh_stage0" >&2
    status=1
  fi
  ELISA_GATE_FRESH_STAGE0="" bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$gate_fresh_stage0" || status=1
  rm -f "$gate_fresh_stage0_reference"
  return "$status"
}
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

source "$REPO_ROOT/test/parity/shared/gate_runner/gate_prebuild.sh"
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
# Stage0 is checked once here for every check, as Stage1 is above: the checks' own Stage0
# freshness checks skip this binary while it keeps this modification time
# (scripts/assert_stage0_fresh.sh), and gate_freshness_close checks it in full again.
gate_fresh_stage0=""
gate_stage0_real="${ELISA_S0_REAL:-$ELISACORE_BIN}"
if [[ "$(basename -- "$gate_stage0_real")" != s0cache && -x "$gate_stage0_real" ]]; then
  bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$gate_stage0_real" || exit $?
  gate_fresh_stage0="$(cd -- "$(dirname -- "$gate_stage0_real")" && pwd)/$(basename -- "$gate_stage0_real")"
  gate_fresh_stage0_reference="$(mktemp "${TMPDIR:-/tmp}/elisa-gate-fresh-stage0.XXXXXX")"
  touch -r "$gate_fresh_stage0" "$gate_fresh_stage0_reference"
  gate_fresh_stage0_hash="$(elisa_sha256 "$gate_fresh_stage0" | cut -d' ' -f1)"
  export ELISA_GATE_FRESH_STAGE0="$gate_fresh_stage0|$gate_fresh_stage0_reference"
fi

# How many checks run at once. Memory, not cores, is the limit: a Stage1 compile peaks in the
# gigabytes, and a host that swaps makes the checks that time programs report timeouts that are
# not real. The pool is therefore sized by free memory. ELISA_GATE_JOBS sets it directly, and
# ELISA_GATE_JOBS=1 runs the checks one after the other, for a check that is sensitive to load.
source "$REPO_ROOT/test/parity/shared/gate_runner/gate_memory_jobs.sh"
GATE_JOBS="${ELISA_GATE_JOBS:-$(gate_jobs_by_memory)}"
# A check that runs its own programs in parallel gets its share of the host (the host's width
# divided by the pool, at least 2), never every core. A long check is split into shards (see
# SHARDS below) instead of being given more processes.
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

# The content hash of the tree is taken once, before any check starts: checks create and delete
# scratch files inside test/ while they run.
if _tree_hash="$(python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_tree_hash.py" "$REPO_ROOT")"; then
  export ELISA_GATE_TREE_HASH="$_tree_hash"
else
  # A tree that cannot be hashed in full must never produce a cached result.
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

# The same for the toolchain: the environment, the tool binaries and their shared libraries.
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
# Every check's wall time, printed as a table at the end. ELISA_GATE_QUIET=1 leaves it out.
timings_file="$(mktemp)"

# The checks, in the order they are listed below. gate_dispatch.py starts them longest first,
# by their last measured time (build/gate-timings.tsv, else the committed gate_timings.tsv).
resultdir="$(mktemp -d)"

# push NAME COMMAND...: one check. A smoke is named by its file name; the checks listed by
# hand below have descriptive names. available_checks counts every check, in the profile or
# not, for the profile's header line.
declare -a JOB_NAMES JOB_CMDS
available_checks=0
push() {
  available_checks=$((available_checks + 1))
  in_profile "$1" || return 0
  in_product_phase "${@:2}" || return 0
  local command_words
  JOB_NAMES+=("$1"); shift
  printf -v command_words '%s\037' "$@"
  JOB_CMDS+=("$command_words")
}

# SHARDS. A smoke that sweeps many independent programs declares `# gate-shards: N` and picks
# its share through ELISA_GATE_SHARD (regression_sweep in test/repro/regression_programs.sh).
# It runs as N checks, `NAME [K/N]`, so one long sweep does not hold a single pool slot for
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
# The sweeps under test/ and their declarations, read together once rather than once a check:
# SWEEP_SCRIPTS[i] declares `# gate-shards: SWEEP_DECLARATIONS[i]`.
SWEEP_SCRIPTS=() SWEEP_DECLARATIONS=()
while IFS= read -r sweep_line; do
  SWEEP_SCRIPTS+=("${sweep_line%%:# gate-shards: *}")
  SWEEP_DECLARATIONS+=("${sweep_line#*:# gate-shards: }")
done < <(grep -r -m1 -H --include='*.sh' -E '^# gate-shards: [0-9]' "$REPO_ROOT/test")
# push_sweep NAME SCRIPT: one check, or its shards when SCRIPT declares `# gate-shards: N`.
push_sweep() {
  local name="$1" script="$2" declaration="" index shard_count="" shard_limit="" shard_number
  if [[ "$script" == "$REPO_ROOT/test/"* ]]; then
    for ((index = 0; index < ${#SWEEP_SCRIPTS[@]}; index++)); do
      [[ "${SWEEP_SCRIPTS[index]}" == "$script" ]] && { declaration="${SWEEP_DECLARATIONS[index]}"; break; }
    done
  else
    declaration="$(grep -m1 -E '^# gate-shards: [0-9]' "$script")"
    declaration="${declaration#\# gate-shards: }"
  fi
  [[ "$declaration" =~ ^([0-9]+)(,\ at\ most\ ([0-9]+))? ]] && shard_count="${BASH_REMATCH[1]}" shard_limit="${BASH_REMATCH[3]}"
  if [[ -z "$shard_count" || "$shard_count" -le 1 || "${ELISA_GATE_NO_SHARDS:-0}" == 1 ]]; then
    push "$name" "$script"
    return 0
  fi
  shard_count=$((shard_count * shard_scale))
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
push_smoke() { push_sweep "${1##*/}" "$1"; }

push_sweep "behavioural differential corpus (ratchet)" "$REPO_ROOT/test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh"
push "runtime drift guard (elisacore_std in sync)" "$REPO_ROOT/scripts/check_runtime_drift.sh"
push "seeded stress (module-private state, both compilers, executed)" "$REPO_ROOT/test/stress/run_stress.sh"
push "lexer parity (stage1 == stage0)" "$REPO_ROOT/test/parity/lexer_and_parser/lexer/run_parity.sh"
# The checks below that run Stage0's `go test` suites for their oracle each write it into a
# folder of their own, so they run on the pool beside everything else.
push "parser acceptance parity (stage1 == stage0)" "$REPO_ROOT/test/parity/lexer_and_parser/syntax_parity/parser_acceptance_diff.sh"
push "semantic acceptance parity (stage1 == stage0)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/semantic_acceptance_diff.sh"
push_sweep "diagnostics message parity (stage1 covers stage0)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/diagnostics_diff.sh"
push "internal-suite differential (ratchet)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/semantic_internal_diff.sh"
push "parse-error message parity (ratchet)" "$REPO_ROOT/test/parity/lexer_and_parser/syntax_parity/parse_error_message_diff.sh"
# Each area folder of test/fixtures/diagnostics carries its own diagnostic_counts.baseline.tsv.
push "diagnostic breadth baseline" "$REPO_ROOT/test/breadth/run.sh" --folder-baselines "$REPO_ROOT"/test/fixtures/diagnostics/*/
push "diagnostic line parity (ratchet)" "$REPO_ROOT/test/parity/semantic_analysis/diagnostics_oracles/diagnostic_line_parity.sh"

# Every *_smoke.sh below test/parity is a check, named by its file name and listed in that order.
# A smoke that says `# gate-manual: REASON` on a line of its own is left out and listed with
# its reason before the run: a check that needs a decision or a setup the gate cannot supply.
# ELISA_GATE_MANUAL=1 runs those too.
MANUAL_CHECKS=()
manual_smokes=$'\n'"$(grep -r -m1 -H --include='*_smoke.sh' -E '^# gate-manual: .' "$REPO_ROOT/test/parity")"
while IFS= read -r smoke; do
  if [[ "${ELISA_GATE_MANUAL:-0}" != 1 && "$manual_smokes" == *$'\n'"$smoke:# gate-manual: "* ]]; then
    manual_reason="${manual_smokes#*$'\n'"$smoke:# gate-manual: "}"
    MANUAL_CHECKS+=("${smoke##*/}: ${manual_reason%%$'\n'*}")
    continue
  fi
  push_smoke "$smoke"
done < <(find "$REPO_ROOT/test/parity" -type f -name '*_smoke.sh' | awk -F/ '{ print $NF "\t" $0 }' | sort | cut -f2-)

# Every check is one pool job; none waits on another.
total_checks=${#JOB_NAMES[@]}
if [[ "$GATE_PROFILE" == full ]]; then
  echo "stage1 parity gate — ${total_checks} checks, ${GATE_JOBS} at a time:"
else
  echo "stage1 parity gate [PROFILE: $GATE_PROFILE] — ${total_checks} of ${available_checks} checks, ${GATE_JOBS} at a time:"
fi
if [[ ${#MANUAL_CHECKS[@]} -gt 0 ]]; then
  echo "  NOT RUN, manual checks: ${#MANUAL_CHECKS[@]} (ELISA_GATE_MANUAL=1 runs them)"
  printf '   %s\n' "${MANUAL_CHECKS[@]}"
fi
if [[ ${#NIGHTLY_SKIPPED[@]} -gt 0 ]]; then
  echo "  LEFT TO THE NIGHTLY GATE: ${#NIGHTLY_SKIPPED[@]} checks (--profile nightly runs them)"
fi
if [[ ${#SLOW_SKIPPED[@]} -gt 0 ]]; then
  echo "  SKIPPING ${#SLOW_SKIPPED[@]} checks measured over ${GATE_MAX_SECONDS}s (run --profile full before committing):"
  printf '%s\n' "${SLOW_SKIPPED[@]}" | sort -rn | sed 's/^/   /'
fi

# One record per check for the dispatcher: the result directory, the name and the command
# words, each ended by a NUL, and an empty word to end the record. Paths may contain spaces.
: > "$resultdir/cmdlist"
for i in "${!JOB_NAMES[@]}"; do
  {
    printf '%s\0%s\0' "$resultdir" "${JOB_NAMES[$i]}"
    printf '%s' "${JOB_CMDS[$i]}" | tr '\037' '\0'
    printf '\0'
  } >> "$resultdir/cmdlist"
done

# Dispatch. macOS system Python can add LIBRARY_PATH and SDKROOT as it starts, so the caller's
# values are handed over for the dispatcher to restore: the workers then link in the same
# environment as the freshness check above.
export ELISA_GATE_DISPATCH_LIBRARY_PATH_SET="${LIBRARY_PATH+x}"
export ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE="${LIBRARY_PATH-}"
export ELISA_GATE_DISPATCH_SDKROOT_SET="${SDKROOT+x}"
export ELISA_GATE_DISPATCH_SDKROOT_VALUE="${SDKROOT-}"
dispatch_status=0
# Stage0 lets its heap grow well past its live data to spend less time collecting, which suits
# one large compile but not dozens at once. A soft limit per Stage0 process lets more checks
# fit in memory. A GOMEMLIMIT already set wins.
export GOMEMLIMIT="${GOMEMLIMIT:-4GiB}"
# The checks' memory budget, measured now that the prebuilds have ended.
GATE_MEMORY_KB="$(gate_memory_budget_kb)"
"$ELISA_TOOL_PYTHON" "$REPO_ROOT/test/parity/shared/gate_runner/gate_dispatch.py" "$resultdir" "$REPO_ROOT" "$GATE_JOBS" $GATE_MEMORY_KB || dispatch_status=$?
gate_reporter_built || exit 2
unset ELISA_GATE_DISPATCH_LIBRARY_PATH_SET ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE
unset ELISA_GATE_DISPATCH_SDKROOT_SET ELISA_GATE_DISPATCH_SDKROOT_VALUE

skipped_checks=()
for f in "$resultdir"/*.result; do
  [[ -f "$f" ]] || continue
  st="$(head -1 "$f" | cut -f1)"
  el="$(head -1 "$f" | cut -f2)"
  nm="$(head -1 "$f" | cut -f3-)"
  [[ "$st" == FAIL ]] && { printf '  FAIL %s\n' "$nm"; tail -n +2 "$f"; }
  if [[ "$st" == SKIP ]]; then
    skipped_checks+=("$nm: $(sed -n 2p "$f")")
    continue
  fi
  printf '%s\t%s\n' "$el" "$nm" >> "$timings_file"
  if [[ "$st" == ok ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); failed_names+=("$nm"); fi
done
recorded_checks=$((pass + fail + ${#skipped_checks[@]}))
if ! gate_freshness_close; then
  echo "parity gate INCONCLUSIVE: the checks ran against a product that is no longer fresh" >&2
  fail=$((fail + 1))
  failed_names+=("stage1 product freshness at the end of the run")
fi
if ! gate_stage0_freshness_close; then
  echo "parity gate INCONCLUSIVE: the checks ran against a Stage0 that is no longer fresh" >&2
  fail=$((fail + 1))
  failed_names+=("stage0 freshness at the end of the run")
fi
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
  # Checks that skipped themselves, and passing ones that left out some of their cases.
  skipped_logs="$(grep -l -E '(^|[^A-Za-z_])SKIP([^A-Za-z_]|$)' "$ELISA_GATE_LOG_DIR"/*.log 2>/dev/null || true)"
  if [[ -n "$skipped_logs" ]]; then
    echo "checks whose log mentions SKIP ($(printf '%s\n' "$skipped_logs" | wc -l | tr -d ' ')), logs in $ELISA_GATE_LOG_DIR:"
    printf '%s\n' "$skipped_logs" | while IFS= read -r l; do
      printf '  %s: %s\n' "$(basename "$l" .log)" "$(grep -m1 -E '(^|[^A-Za-z_])SKIP([^A-Za-z_]|$)' "$l" | cut -c1-110)"
    done
  fi
fi

# What every check measured in this run, for the next run's order and for `--profile quick`. A
# cached check reports 0 s, which is not a measurement, so it keeps its previous time.
mkdir -p "$(dirname "$GATE_TIMINGS_LIVE")"
python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_timings.py" "$GATE_TIMINGS_LIVE" "$timings_file"
if [[ -n "$GATE_SKIP_TIMINGS" ]]; then
  python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_timings.py" "$GATE_SKIP_TIMINGS" "$timings_file" --least
fi
if [[ -z "${ELISA_GATE_QUIET:-}" ]]; then
  echo "----------------------------------------"
  echo "slowest checks (seconds):"
  sort -rn "$timings_file" | head -12 | awk -F'\t' '{printf "  %5ds  %s\n", $1, $2}'
  printf '  %5ds  TOTAL\n' "$(awk -F'\t' '{t+=$1} END{print t}' "$timings_file")"
fi
rm -f "$timings_file"
if [[ -n "${ELISA_S0_CACHE_STATS:-}" && -f "$ELISA_S0_CACHE_STATS" ]]; then
  # The stats file holds `KIND<TAB>MODE<TAB>REASON` for every Stage0 question.
  echo "stage0 oracle cache: $(awk -F'\t' '{n[$1]++} END{for (k in n) printf "%s=%s ", k, n[k]}' "$ELISA_S0_CACHE_STATS")"
  echo "  by mode: $(awk -F'\t' '$1!="bypass"{n[$1"/"$2]++} END{for (k in n) printf "%s=%s ", k, n[k]}' "$ELISA_S0_CACHE_STATS")"
  rm -f "$ELISA_S0_CACHE_STATS"
fi
echo "----------------------------------------"
echo "$pass passed, $fail failed, ${#skipped_checks[@]} skipped"
if [[ ${#skipped_checks[@]} -ne 0 ]]; then
  echo "skipped, so nothing is known of them here:"
  printf '  - %s\n' "${skipped_checks[@]}"
fi
if [[ $fail -eq 0 ]]; then
  if [[ "$GATE_PROFILE" == full || "$GATE_PROFILE" == nightly ]]; then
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
