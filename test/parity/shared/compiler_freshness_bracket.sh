# shellcheck shell=bash
# Check that both compilers are fresh ONCE around a batch of compiles, not once per compile.
#
# Every Stage1 compile through scripts/elisac_stage1.sh first runs the freshness guard
# (scripts/assert_stage1_fresh.sh): about a third of a second of Python that confirms no
# compiler input is newer than the product. A check that compiles a thousand programs pays
# that a thousand times, and the corpus workers paid the Stage0 guard once per batch too.
#
# The bracket keeps the same guarantee for the whole batch:
#   open   runs both guards, records a SHA-256 of both compiler binaries, and exports
#          ELISA_ALLOW_STALE_STAGE1=1 and ELISA_ALLOW_STALE_STAGE0=1 so the compiles inside
#          skip their own guard.
#   close  runs both guards again and compares the hashes. A source edited during the batch
#          is newer than the product at close; a product reseeded or rebuilt during the batch
#          has a different hash. Either fails the check, so no compile in the batch can have
#          used a stale or swapped compiler without the check going red.
#
#   source "$ROOT/test/parity/shared/compiler_freshness_bracket.sh"
#   compiler_freshness_bracket_open "$STAGE1_BINARY" "$STAGE0_BINARY" || exit $?
#   ... compile everything ...
#   compiler_freshness_bracket_close || status=1
#
# Arguments after the two binaries are `env` arguments for the Stage1 guard, for a check
# whose compiles run the wrapper in a trimmed environment (driver_acceptance runs it with
# `env -u ELISACORE_BIN -u ELISA_CORE -u REPO_ROOT`): the bracket then judges the product in
# the same environment the skipped per-compile guards would have.
#
# A check that never runs Stage0 passes "" as the Stage0 binary; only Stage1 is bracketed.
#
# A caller that already set ELISA_ALLOW_STALE_STAGE1=1 or ELISA_ALLOW_STALE_STAGE0=1 keeps
# that choice: the guard it switched off stays off at open and at close.

compiler_freshness_bracket_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
compiler_freshness_bracket_stage1=""
compiler_freshness_bracket_stage0=""
compiler_freshness_bracket_hashes=""
compiler_freshness_bracket_stage1_environment=()
compiler_freshness_bracket_skip_stage1="${ELISA_ALLOW_STALE_STAGE1:-0}"
compiler_freshness_bracket_skip_stage0="${ELISA_ALLOW_STALE_STAGE0:-0}"

compiler_freshness_bracket_guards() {
    if [ "$compiler_freshness_bracket_skip_stage1" != 1 ]; then
        env -u ELISA_ALLOW_STALE_STAGE1 ${compiler_freshness_bracket_stage1_environment[@]+"${compiler_freshness_bracket_stage1_environment[@]}"} \
            bash "$compiler_freshness_bracket_root/scripts/assert_stage1_fresh.sh" "$compiler_freshness_bracket_stage1" >&2 || return $?
    fi
    if [ "$compiler_freshness_bracket_skip_stage0" != 1 ] && [ -n "$compiler_freshness_bracket_stage0" ]; then
        env -u ELISA_ALLOW_STALE_STAGE0 \
            bash "$compiler_freshness_bracket_root/scripts/assert_stage0_fresh.sh" "$compiler_freshness_bracket_stage0" >&2 || return $?
    fi
}

compiler_freshness_bracket_hash() {
    shasum -a 256 "$compiler_freshness_bracket_stage1" ${compiler_freshness_bracket_stage0:+"$compiler_freshness_bracket_stage0"} 2>/dev/null
}

# compiler_freshness_bracket_open <stage1-binary> <stage0-binary> [stage1-guard env arguments...]
compiler_freshness_bracket_open() {
    compiler_freshness_bracket_stage1="$1"
    compiler_freshness_bracket_stage0="$2"
    shift 2
    compiler_freshness_bracket_stage1_environment=("$@")
    compiler_freshness_bracket_guards || return $?
    compiler_freshness_bracket_hashes="$(compiler_freshness_bracket_hash)"
    export ELISA_ALLOW_STALE_STAGE1=1 ELISA_ALLOW_STALE_STAGE0=1
}

compiler_freshness_bracket_close() {
    local status=0
    [ "$compiler_freshness_bracket_skip_stage1" = 1 ] || unset ELISA_ALLOW_STALE_STAGE1
    [ "$compiler_freshness_bracket_skip_stage0" = 1 ] || unset ELISA_ALLOW_STALE_STAGE0
    compiler_freshness_bracket_guards || status=$?
    if [ "$(compiler_freshness_bracket_hash)" != "$compiler_freshness_bracket_hashes" ]; then
        echo "a compiler binary changed while this check was compiling with it:" >&2
        echo "  $compiler_freshness_bracket_stage1" >&2
        echo "  $compiler_freshness_bracket_stage0" >&2
        status=1
    fi
    return "$status"
}
