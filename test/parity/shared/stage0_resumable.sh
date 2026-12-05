# shellcheck shell=bash
# Run Stage0 until its build completes. A large program can make Stage0 save an
# analysis checkpoint and exit 75 ("build incomplete: ... rerun the same build to
# continue"); the next run with the same arguments resumes from that checkpoint.
# Any other exit status is returned unchanged.
#
#     source "$REPO_ROOT/test/parity/shared/stage0_resumable.sh"
#     stage0_until_complete "$ELISACORE_BIN" -emit obj -o out.o program.elisa
stage0_until_complete() {
    local status
    while true; do
        "$@" && status=0 || status=$?
        [[ "$status" == 75 ]] || return "$status"
    done
}
