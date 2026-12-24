# shellcheck shell=bash
# Run Stage0 until its build completes. A large program can make Stage0 save an
# analysis checkpoint and exit 75 ("build incomplete: ... rerun the same build to
# continue"); the next run with the same arguments resumes from that checkpoint.
# A run that comes no further than the one before it is followed by one that does
# not stop. Any other exit status is returned unchanged.
#
#     source "$REPO_ROOT/test/parity/shared/stage0_resumable.sh"
#     stage0_until_complete "$ELISACORE_BIN" -emit obj -o out.o program.elisa
. "$(dirname -- "${BASH_SOURCE[0]}")/../../../scripts/stage1_build_support/stage0_progress.sh"

stage0_until_complete() {
    local status messages reached="" progress bootstrap="${ELISACORE_ANALYSIS_BOOTSTRAP-}"
    messages="$(mktemp "${TMPDIR:-/tmp}/stage0-messages.XXXXXX")"
    while true; do
        ELISACORE_ANALYSIS_BOOTSTRAP="$bootstrap" "$@" 2> "$messages" && status=0 || status=$?
        cat "$messages" >&2
        [[ "$status" == 75 ]] || break
        progress="$(stage0_progress "$messages")"
        stage0_got_further "$reached" "$progress" || bootstrap=0
        reached="${progress:-$reached}"
    done
    rm -f "$messages"
    return "$status"
}
