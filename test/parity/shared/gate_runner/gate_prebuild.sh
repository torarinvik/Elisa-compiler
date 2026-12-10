# shellcheck shell=bash
# The artifacts every check shares, built once per gate run before the checks start. Sourced
# by run_all.sh, which has set REPO_ROOT, ELISA_CORE, STAGE1_BIN, RUNTIME_OBJ and
# GATE_PRODUCT_PHASE.
#
# Each artifact has a fixed output path, so checks that each built their own would rebuild the
# same bytes many times and race on the path. Freshness is kept: every gate run builds them
# from the current sources, once.
#
# Stage0, the easm project driver and emit_native are built before any check starts. The
# shared reporter (build/parse_report, a Stage1 artifact) builds beside the checks that never
# use it: its build writes its exit status to ELISA_GATE_REPORTER_STATUS, and gate_dispatch.py
# holds the checks that use it until then. gate_reporter_built, called after the checks, stops
# the run when that build failed.

export ELISACORE_BIN="${ELISACORE_BIN:-$ELISA_CORE/compiler/bin/elisac}"
# If the caller already routed the oracle through tools/s0cache, the real binary is in
# ELISA_S0_REAL. Build that, never the wrapper's path, which a build would overwrite.
S0_BUILD_TARGET="${ELISA_S0_REAL:-$ELISACORE_BIN}"
reporter_build=""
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
  # The easm driver and emit_native are Stage0 compiles of programs that include compiler
  # sources, and each needs several gigabytes, so they run at the same time only when free
  # memory allows the gate a pool of 8 or more; a workstation builds them one after the other.
  # Each builder publishes atomically, so a check that finds an artifact missing builds it
  # itself, and reports why when it cannot.
  source "$REPO_ROOT/test/parity/shared/gate_runner/gate_memory_jobs.sh"
  # A build that stops early leaves the previous artifact, if any, in place: a refused source,
  # or Stage0 saving its analysis checkpoint on a cold start. Say so, since every check that
  # uses the artifact then builds it again, finishing the build or reporting the refusal.
  build_easm_driver() {
    REPO_ROOT="$REPO_ROOT" bash "$REPO_ROOT/test/parity/shared/build_easm_project_driver.sh" >/dev/null 2>&1 ||
      echo "prebuild: build/easm_project_driver was not built here; the checks that use it build it themselves" >&2
  }
  build_emit_native() {
    REPO_ROOT="$REPO_ROOT" bash "$REPO_ROOT/test/parity/shared/build_emit_native.sh" >/dev/null 2>&1 ||
      echo "prebuild: build/emit_native was not built here; the checks that use it build it themselves" >&2
  }
  if (( $(gate_jobs_by_memory) >= 8 )); then
    build_easm_driver & easm_driver_build=$!
    build_emit_native & emit_native_build=$!
    wait "$easm_driver_build" "$emit_native_build" || true
  else
    build_easm_driver; build_emit_native
  fi
  # The reporter is built by the product: built by Stage0, every semantic check would test
  # the oracle instead of the product. Its status file appears only once the build has ended.
  reporter_folder="$(mktemp -d)"
  export ELISA_GATE_REPORTER_STATUS="$reporter_folder/status"
  (
    export REPO_ROOT ELISA_STAGE1_BIN="$STAGE1_BIN" ELISA_RUNTIME_OBJ="$RUNTIME_OBJ"
    # The build holds one of the dispatcher's workers, so it emits its object on a check's
    # share of the host, as a check's own compiles do.
    export ELISA_STAGE1_JOBS="${ELISA_STAGE1_JOBS:-${ELISA_JOBS:-2}}"
    status=0
    # With the reporter, its table of findings on the compiler's own sources, which the
    # checks that read it would otherwise each write at the same moment.
    ( source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
      source "$REPO_ROOT/test/parity/shared/source_reports.sh" ) > "$reporter_folder/log" 2>&1 || status=$?
    echo "$status" > "$reporter_folder/status.partial" && mv "$reporter_folder/status.partial" "$ELISA_GATE_REPORTER_STATUS"
  ) &
  reporter_build=$!
  export ELISA_GATE_PREBUILT=1
fi

# gate_reporter_built: after the checks, whether the reporter built; on failure its log and
# the error, and run_all.sh stops.
gate_reporter_built() {
  [[ -n "$reporter_build" ]] || return 0
  wait "$reporter_build"
  local status
  status="$(cat "$ELISA_GATE_REPORTER_STATUS" 2>/dev/null || echo 1)"
  if [[ "$status" != 0 ]]; then
    cat "$reporter_folder/log" >&2
    echo "error: could not build stage1 parse_report, which the remaining checks use" >&2
  fi
  rm -rf "$reporter_folder"
  [[ "$status" == 0 ]]
}
