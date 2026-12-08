# shellcheck shell=bash
# Whether a tool that Stage0 builds from an Elisa program is older than what it was built from.
# Sourced by build_easm_project_driver.sh and build_emit_native.sh; expects REPO_ROOT and
# ELISACORE_BIN.
#
#   newer_than_closure ARTIFACT PROGRAM
#
# Succeeds, calling ARTIFACT stale, when a file of PROGRAM's include closure (as Stage0's
# `-emit deps` lists it) is newer than ARTIFACT, or any file under src/ or elisacore_std/ that is
# not an Elisa source: the C sources of the LLVM bridge and the interface files. These tools
# include the backend and the parser, not the semantic passes or the driver, so an edit there
# leaves them as they are. When Stage0 cannot list the closure, every file under src/ and
# elisacore_std/ counts.
newer_than_closure() {
    local artifact="$1" program="$2" closure path
    if closure="$("$ELISACORE_BIN" -emit deps "$program" 2>/dev/null)" && [[ -n "$closure" ]]; then
        while IFS= read -r path; do
            [[ "$path" -nt "$artifact" ]] && return 0
        done <<< "$closure"
        find "$REPO_ROOT/src" "$REPO_ROOT/elisacore_std" -type f ! -name '*.elisa' -newer "$artifact" -print -quit | grep -q .
    else
        find "$REPO_ROOT/src" "$REPO_ROOT/elisacore_std" -type f -newer "$artifact" -print -quit | grep -q .
    fi
}
