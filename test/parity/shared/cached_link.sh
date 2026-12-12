# Links test executables through a cache keyed by the linker inputs.
#
# macOS scans every newly written executable on its first launch, which costs 50-200 ms
# of wall time per test program, often more than compiling and linking it. A check that
# links hundreds of small programs pays that on every run although most programs are the
# same bytes as last time. Linking through this cache keeps one copy per distinct input
# and hands the caller a hard link to it, so an unchanged program is launched from a file
# the system has already scanned.
#
# Source this file after scripts/platform.sh (for elisa_sha256), then call
#   elisa_cached_link OUTPUT OBJECT... [-- LINK_FLAGS...]
# It writes the linker's errors to OUTPUT.linkerr and returns the linker's status.
# ELISA_LINK_CACHE_DIR picks the cache folder (default $ROOT/build/linked-exe-cache);
# ELISA_LINK_CACHE=0 links straight to OUTPUT.

ELISA_LINK_CACHE_DIR="${ELISA_LINK_CACHE_DIR:-$ROOT/build/linked-exe-cache}"

elisa_cached_link() {
    local output="$1"
    shift
    local inputs=() flags=()
    while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
        inputs+=("$1")
        shift
    done
    [ "$#" -gt 0 ] && shift
    flags=("$@")
    if [ "${ELISA_LINK_CACHE:-1}" = 0 ]; then
        clang -o "$output" "${inputs[@]}" ${flags[@]+"${flags[@]}"} 2>"$output.linkerr"
        return
    fi
    mkdir -p "$ELISA_LINK_CACHE_DIR"
    # The key covers every input's bytes, the flags and the linker driver.
    local key
    key="$( { elisa_sha256 "${inputs[@]}" | awk '{print $1}'; printf '%s\n' ${flags[@]+"${flags[@]}"} "$(command -v clang)"; } | elisa_sha256 | awk '{print $1}')"
    local cached="$ELISA_LINK_CACHE_DIR/$key"
    if [ ! -x "$cached" ]; then
        # Link to a private name and rename, so a concurrent check never runs a half-written file.
        local partial="$cached.$$.$RANDOM"
        if ! clang -o "$partial" "${inputs[@]}" ${flags[@]+"${flags[@]}"} 2>"$output.linkerr"; then
            rm -f "$partial"
            return 1
        fi
        mv -f "$partial" "$cached"
    else
        # Mark it used for the prune; this keeps the bytes, so no new scan.
        touch "$cached"
    fi
    : >"$output.linkerr"
    ln -f "$cached" "$output" 2>/dev/null || cp -f "$cached" "$output"
}

# Removes cached executables nobody linked for a week, keeping the cache bounded.
elisa_cached_link_prune() {
    [ -d "$ELISA_LINK_CACHE_DIR" ] || return 0
    find "$ELISA_LINK_CACHE_DIR" -type f -mtime +7 -delete 2>/dev/null || true
}
