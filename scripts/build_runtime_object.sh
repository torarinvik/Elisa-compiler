#!/usr/bin/env bash
# Build the complete runtime object used by native and self-hosting links.
#
# SELF-HOSTED: the object is compiled by the stage1 product, not by stage0. The product
# is the compiler every downstream project uses, so the runtime it links must be the
# runtime that compiler produces -- one compiler for the program and its runtime, one
# codegen to trust. stage0's part in the bootstrap ends at the seed, which links the
# product against the weak profiler-hook fallbacks alone and needs no runtime object;
# that is what lets the product build the runtime rather than the other way round.
#
# The runtime must be compiled without whole-module dead-code elimination: the stage1
# product references helpers that a small probe program does not reach. The final linker
# performs dead stripping, so retaining the definitions here is both complete and small
# in the resulting executable.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/platform.sh"  # host flags/paths: scripts/platform.sh

ROOT="$(cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_SCRIPT="$ROOT/scripts/build_runtime_object.sh"
PRODUCT="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PRODUCT_IDENTITY_PATH="${ELISA_RUNTIME_PRODUCT_IDENTITY_PATH:-$PRODUCT}"
OUT="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
RUNTIME_OVERFLOW="${ELISA_RUNTIME_OVERFLOW:-default}"
# Match the backend's effective FP policy; strict overrides all fast-math
# opt-ins, and a nonempty environment value enables either switch.
RUNTIME_FP_MODE=default
if [[ -n "${ELISACORE_STRICT_FP:-}" ]]; then
  RUNTIME_FP_MODE=strict
elif [[ -n "${ELISACORE_FAST_MATH:-}" ]]; then
  RUNTIME_FP_MODE=fast
fi
ELISA_CLANG_TOOL="${ELISA_CLANG:-$(command -v clang || true)}"
case "$RUNTIME_OVERFLOW" in
  default|wrap|trap) ;;
  *) echo "ELISA_RUNTIME_OVERFLOW must be default, wrap or trap (got $RUNTIME_OVERFLOW)" >&2; exit 2 ;;
esac
# Host predicates, exactly as scripts/elisac_stage1.sh exports them. This script calls the RAW
# product, which reads its `ELISA_TARGET_OS_*` / `ARCH_*` consts from these flags and defaults
# to macOS/arm64 without them. Called directly on a Linux x86-64 host (a gate check, a smoke),
# it built a DARWIN runtime: perf_cores referenced sysctlbyname and the arena mmap'd with
# MAP_ANON=0x1000, so every region allocation panicked ("arena allocation failed", exit 134)
# -- 20+ fabricated differential-corpus mismatches.
elisa_export_host_predicates
# Position-independent on Linux. This object is linked into Python extension modules as well
# as executables, and a Linux shared object accepts no other kind of code.
if [[ "$(uname -s)" == "Linux" ]]; then export ELISA_STAGE1_PIC="${ELISA_STAGE1_PIC:-1}"; fi

[[ -x "$PRODUCT" ]] || {
  echo "missing stage1 product: $PRODUCT (run: $ROOT/scripts/elisac_stage1.sh --seed, which builds the runtime after the product)" >&2
  exit 2
}
[[ -x "$ELISA_CLANG_TOOL" ]] || {
  echo "missing clang for profiler hook fallback: $ELISA_CLANG_TOOL" >&2
  exit 2
}
mkdir -p "$(dirname "$OUT")"
# ATOMIC, and only when stale. This used to emit straight onto $OUT; six gate checks call this
# script, so a rebuild mid-gate truncated the object under a sibling's link and backend_native
# reported "Undefined symbols for architecture arm64" for cases that link fine alone
# (2026-09-07, four consecutive gates). Same shape as build_emit_native.sh.
SRC="$ROOT/elisacore_std/native_runtime_support.elisa"
if command -v sha256sum >/dev/null 2>&1; then
  HASH_COMMAND=(sha256sum)
elif command -v shasum >/dev/null 2>&1; then
  HASH_COMMAND=(shasum -a 256)
else
  echo "missing SHA-256 tool (sha256sum or shasum)" >&2
  exit 2
fi
# The runtime goes where its compiler goes, so it is built for the same processor. Another
# target has its own.
if [[ -z "${ELISA_STAGE1_TRIPLE:-}" ]]; then
  ELISACORE_TARGET_CPU="$(elisa_product_processor)"
  export ELISACORE_TARGET_CPU
fi
# The processor the object is built for: the one ELISACORE_TARGET_CPU names, else this machine's
# own, with everything it can do. The compiler chooses the same way.
runtime_processor() {
  local requested="${ELISACORE_TARGET_CPU:-}"
  case "$requested" in
    ''|[Nn][Aa][Tt][Ii][Vv][Ee]|[Hh][Oo][Ss][Tt]) ;;
    *) printf 'named %s\n' "$requested"; return ;;
  esac
  case "$ELISA_HOST_OS" in
    Darwin) printf 'host %s\n' "$(sysctl -n machdep.cpu.brand_string)" ;;
    # The first processor's lines, up to the empty one, without those that change while it runs.
    Linux) awk -F '[ \t]*:[ \t]*' '/^$/ { exit } $1 ~ /^(model name|flags|Features|CPU (implementer|variant|part))$/ { print "host", $1, $2 }' /proc/cpuinfo ;;
    *) printf 'host %s\n' "${PROCESSOR_IDENTIFIER:-unknown}" ;;
  esac
}
runtime_input_digest() {
  local product_digest processor
  product_digest="$(runtime_object_digest "$PRODUCT")" || return
  processor="$(runtime_processor)" || return
  # Conservatively cover the entire runtime source tree, including interfaces.
  # Content and path hashing detects edited, added, deleted, and backdated
  # includes; the tiny entrypoint's mtime cannot establish runtime freshness.
  {
    find "$ROOT/elisacore_std" -type f \( -name '*.elisa' -o -name '*.elisai' \) \
      -exec "${HASH_COMMAND[@]}" {} + || return
    # The PRODUCT is an input: a reseed changes the compiler that builds the object.
    "${HASH_COMMAND[@]}" "$BUILD_SCRIPT" "$ROOT/scripts/write_profiler_hook_fallbacks.sh" "$ROOT/scripts/profiler_hook_fallbacks.h" "$ELISA_CLANG_TOOL" || return
    printf 'product %s %s\n' "$product_digest" "$PRODUCT_IDENTITY_PATH"
    # So is the optimisation level: an -O0 and an -O2 object are different products.
    printf 'opt-level %s\n' "$RUNTIME_OPT_LEVEL"
    # And the arithmetic mode, which matters for a checked benchmark profile.
    printf 'overflow-mode %s\n' "$RUNTIME_OVERFLOW"
    printf 'fp-mode %s\n' "$RUNTIME_FP_MODE"
    # And the target: an object stamped under other host flags must not count as fresh.
    printf 'host-flags linux=%s windows=%s x86_64=%s\n' "${ELISA_HOST_LINUX:-}" "${ELISA_HOST_WINDOWS:-}" "${ELISA_HOST_X86_64:-}"
    printf 'position-independent %s\n' "${ELISA_STAGE1_PIC:-}"
    # And the processor: its instructions may stop a program on another one.
    printf 'triple %s\nprocessor %s\n' "${ELISA_STAGE1_TRIPLE:-}" "$processor"
  } | LC_ALL=C sort | "${HASH_COMMAND[@]}" | awk '{print $1}'
}
runtime_object_digest() {
  "${HASH_COMMAND[@]}" < "$1" | awk '{print $1}'
}
# Built OPTIMISED. Every program calls into this object on its hottest paths -- AST store row
# access (ctx_aos_store_record) on every packed-node match, arena growth, string compares --
# and at -O0 those helpers were spill-everything code: ~35% of the elisa-proof checker's
# samples. ELISACORE_FORCE_CONTRACTS keeps the runtime's own checks (contracts are erased
# above -O0 otherwise), so only the code quality changes. The backend keeps this unit's
# entry points external at every level (bundled_runtime_build), so -O2 cannot delete them.
# ELISA_RUNTIME_OPT_LEVEL=-O0 restores the unoptimised object.
RUNTIME_OPT_LEVEL="${ELISA_RUNTIME_OPT_LEVEL:--O2}"
case "$RUNTIME_OPT_LEVEL" in
  -O0|-O1|-O2|-O3) ;;
  *) echo "ELISA_RUNTIME_OPT_LEVEL must be -O0, -O1, -O2 or -O3 (got $RUNTIME_OPT_LEVEL)" >&2; exit 2 ;;
esac
INPUT_DIGEST="$(runtime_input_digest)"
STAMP="$OUT.inputs.sha256"
if [[ -s "$OUT" && -f "$STAMP" && "${ELISA_RUNTIME_FORCE:-0}" != 1 ]]; then
  if [[ "$(< "$STAMP")" == "$INPUT_DIGEST $(runtime_object_digest "$OUT")" ]]; then
    exit 0
  fi
fi
TMP="$OUT.$$.tmp"
RUNTIME_TMP="$OUT.runtime.$$.tmp"
HOOK_DIRECTORY="$OUT.hooks.$$"
# A C object names its source file in its symbol table, and so does every program linked with
# it. A fixed file name keeps two builds of the same sources identical byte for byte.
HOOK_SOURCE="$HOOK_DIRECTORY/profiler_hook_fallbacks.c"
HOOK_OBJECT="$HOOK_DIRECTORY/profiler_hook_fallbacks.o"
STAMP_TMP="$STAMP.$$.tmp"
RECHECK_TMP="$OUT.recheck.$$.tmp"
HOOK_PID=""
RECHECK_PID=""
cleanup_runtime_build() {
  local pid
  for pid in "$HOOK_PID" "$RECHECK_PID"; do
    if [[ -n "$pid" ]]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  rm -f "$TMP" "$RUNTIME_TMP" "$STAMP_TMP" "$RECHECK_TMP"
  rm -rf "$HOOK_DIRECTORY"
}
trap cleanup_runtime_build EXIT
mkdir -p "$HOOK_DIRECTORY"
# Prepare the C hook object independently of the Elisa runtime compilation.
(
  # --host-callbacks: the object must link STANDALONE (`clang prog.o elisacore_runtime.o`),
  # not only through the driver, which adds its own weak callback shims and -dead_strip.
  bash "$ROOT/scripts/write_profiler_hook_fallbacks.sh" --host-callbacks >"$HOOK_SOURCE"
  HOOK_FLAGS=(-fno-builtin)
  if [[ "${ELISA_HOST_WINDOWS:-}" == 1 ]]; then
    # MinGW's linker cannot resolve Elisa's direct calls to COFF weak aliases
    # after the hooks have been folded into the relocatable runtime object.
    HOOK_FLAGS+=(-DELISA_STRONG_RUNTIME_HOOKS)
  fi
  "$ELISA_CLANG_TOOL" "${HOOK_FLAGS[@]}" -c -o "$HOOK_OBJECT" "$HOOK_SOURCE"
) &
HOOK_PID=$!
# The raw product, not the elisac_stage1.sh wrapper: the wrapper refuses a product older
# than its sources, and this script is the wrapper's own last step of a seed -- the
# freshness the wrapper would check is the freshness the caller is establishing.
# This entrypoint intentionally compiles the trusted bundled runtime as a standalone unit.
# The product driver normally infers runtime status from flattened compiler sources, but
# direct product invocations do not always preserve include-origin markers.
if [[ "$RUNTIME_OVERFLOW" == default ]]; then
  ELISA_STAGE1_RUNTIME_STD=1 ELISACORE_FORCE_CONTRACTS=1 "$PRODUCT" -emit obj "$RUNTIME_OPT_LEVEL" \
    -o "$RUNTIME_TMP" "$SRC"
else
  ELISA_STAGE1_RUNTIME_STD=1 ELISACORE_FORCE_CONTRACTS=1 "$PRODUCT" -emit obj "$RUNTIME_OPT_LEVEL" \
    "-foverflow=$RUNTIME_OVERFLOW" -o "$RUNTIME_TMP" "$SRC"
fi
wait "$HOOK_PID"
HOOK_PID=""
# Both compiles have read their inputs; digest those again while the objects merge.
runtime_input_digest >"$RECHECK_TMP" &
RECHECK_PID=$!
LINK_INPUTS=("$RUNTIME_TMP" "$HOOK_OBJECT")
if [[ "${ELISA_HOST_OS:-}" == Windows ]]; then
  elisa_archive_objects "$TMP" "${LINK_INPUTS[@]}"
else
  # A partial link merges objects and nothing more: without -nostdlib the macOS driver adds
  # -lSystem, which `ld -r` ignores with a warning on every build.
  "$ELISA_CLANG_TOOL" -nostdlib -r -o "$TMP" "${LINK_INPUTS[@]}"
fi
wait "$RECHECK_PID"
RECHECK_PID=""
if [[ "$INPUT_DIGEST" != "$(< "$RECHECK_TMP")" ]]; then
  echo "runtime inputs changed during build; keeping the previous runtime object" >&2
  exit 2
fi
# NEVER PUBLISH AN EMPTY OBJECT. The stamp beside the object is what makes the next
# build a no-op, so a zero-byte product does not get retried -- it just sits there and
# every downstream link fails with "file is empty", nowhere near this script. That is
# how twenty-odd parity gates went red at once for a reason none of them could name.
if [[ ! -s "$TMP" ]]; then
  echo "refusing to publish an empty runtime object (compiler wrote 0 bytes to $TMP)" >&2
  rm -f "$TMP" "$RUNTIME_TMP" "$STAMP_TMP"
  exit 3
fi
printf '%s %s\n' "$INPUT_DIGEST" "$(runtime_object_digest "$TMP")" > "$STAMP_TMP"
mv -f "$TMP" "$OUT"
mv -f "$STAMP_TMP" "$STAMP"
echo "wrote $OUT"
