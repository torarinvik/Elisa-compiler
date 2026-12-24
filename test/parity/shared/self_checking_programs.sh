#!/usr/bin/env bash
# Programs that check their own answers: each returns 0, or the number of the check that
# failed. Source this file, then call
#
#     run_self_checking_programs PROGRAM...
#
# which builds each program with Stage1 at -O0 and at -O2 and runs it with freed memory
# overwritten (MallocScribble on macOS, MALLOC_PERTURB_ with glibc). The first that does not
# build, or that returns another status, ends the script with a message. Stage0 has no part in
# this: the programs use what only Stage1 has.
run_self_checking_programs() {
    local root program name level status
    root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
    # Not local: the trap reads it after the function has returned.
    self_checking_work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-self-checking.XXXXXX")"
    trap 'rm -rf "$self_checking_work"' EXIT INT TERM HUP
    for program in "$@"; do
        name="$(basename "$program" .elisa)"
        for level in 0 2; do
            bash "$root/scripts/elisac_stage1.sh" -emit exe "-O$level" -o "$self_checking_work/$name" "$program" > "$self_checking_work/build.log" 2>&1 || {
                printf '%s did not build at -O%s:\n%s\n' "$name" "$level" "$(cat "$self_checking_work/build.log")" >&2
                exit 1
            }
            status=0
            MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 "$self_checking_work/$name" > "$self_checking_work/output" || status=$?
            [[ "$status" == 0 ]] || { printf '%s at -O%s failed check %s\n' "$name" "$level" "$status" >&2; exit 1; }
        done
    done
}
