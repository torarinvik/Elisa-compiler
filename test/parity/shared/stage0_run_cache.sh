# shellcheck shell=bash
# Remembered exit codes of programs built by Stage0, for checks that run them (the
# differential corpus). Source it after scripts/platform.sh.
#
# A program Stage0 built is a fixed executable: the same object, linked against the same
# runtime with the same tools, gives the same executable. Running it again gives the same
# exit code only if the program is deterministic, so an exit code is remembered only:
#   - after Stage1's build of the same program returned the same code on the first run (two
#     compilers agreeing is the evidence that the code is the program's answer), and
#   - never for a program that was once seen to answer differently between two runs; such a
#     program is marked and always runs.
# A remembered code is only a first opinion: when Stage1 disagrees with it, the caller runs
# the Stage0 program again, exactly as it would rerun a live answer.
#
# The key covers the object's bytes, the runtime and profiler-hook objects' bytes, the
# linker and link flags, the run time limit, the working directory and the whole
# environment except variables that name per-run temporary files or the Stage1 build.
#
#   stage0_run_cache_open                      parent: fingerprint the tools once, export it
#   stage0_run_cache_key OBJECT                 print the key of the program built from OBJECT
#   stage0_run_cache_get KEY                    print the remembered code, or fail
#   stage0_run_cache_put KEY CODE               remember a code
#   stage0_run_cache_mark_unstable KEY          never remember this program again
#
# The store is build/cache/stage0_runs/ (ELISA_STAGE0_RUN_CACHE_DIR relocates it); every
# entry is a few bytes, and entries unused for two weeks are removed. ELISA_STAGE0_RUN_CACHE=0 turns the cache off.

STAGE0_RUN_CACHE_VERSION=1
STAGE0_RUN_CACHE_MAX_DAYS=14
STAGE0_RUN_CACHE_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
# Variables that differ on every run without changing what a program does.
STAGE0_RUN_CACHE_UNKEYED_ENV='^(ELISA_S0_CACHE_STATS|ELISA_GATE_TREE_HASH|ELISA_GATE_BINS_HASH|PWD|OLDPWD|SHLVL|_|ELISA_STAGE0_RUN_TOOLS)='

stage0_run_cache_enabled() {
    [[ "${ELISA_STAGE0_RUN_CACHE:-1}" != 0 ]]
}

stage0_run_cache_dir() {
    printf '%s\n' "${ELISA_STAGE0_RUN_CACHE_DIR:-$STAGE0_RUN_CACHE_ROOT/build/cache/stage0_runs}"
}

# Fingerprint what every link shares, once per check, in the parent: the resolved clang and
# every library it loads, the system linker, and the runtime and profiler-hook objects.
# Entries unused for STAGE0_RUN_CACHE_MAX_DAYS are removed here too.
stage0_run_cache_open() {
    stage0_run_cache_enabled || return 0
    local clang_path tools
    clang_path="$(command -v clang)" || { export ELISA_STAGE0_RUN_CACHE=0; return 0; }
    clang_path="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$clang_path")"
    tools="$( {
        printf 'clang %s\n' "$clang_path"
        clang --version 2>&1
        elisa_sha256 "$clang_path"
        otool -L "$clang_path" 2>/dev/null | awk 'NR > 1 {print $1}' | while read -r library; do
            [[ -f "$library" ]] && elisa_sha256 "$library"
        done
        ld -v 2>&1
        elisa_sha256 "$(python3 -c 'import os,shutil; print(os.path.realpath(shutil.which("ld") or "/usr/bin/ld"))')"
        elisa_sha256 "$RUNTIME_OBJ" "$PROFILE_HOOK_OBJ" | awk '{print $1}'
    } | elisa_sha256 | awk '{print $1}')"
    [[ -d "$(stage0_run_cache_dir)" ]] \
        && find "$(stage0_run_cache_dir)" -type f -mtime +"$STAGE0_RUN_CACHE_MAX_DAYS" -delete 2>/dev/null
    export ELISA_STAGE0_RUN_TOOLS="$tools"
}

stage0_run_cache_key() {
    local object="$1"
    # Without the parent's tool fingerprint there is no complete key: print nothing.
    [[ -n "${ELISA_STAGE0_RUN_TOOLS:-}" && -f "$object" ]] || return 1
    {
        printf 'stage0-run-cache v%s\n' "$STAGE0_RUN_CACHE_VERSION"
        printf 'tools %s\n' "$ELISA_STAGE0_RUN_TOOLS"
        elisa_sha256 "$object" | awk '{print $1}'
        printf 'link %s|%s|%s|%s\n' "${ELISA_LD_DEAD_STRIP:-}" "${ELISA_LINK_EXE_FLAGS:-}" \
            "${ELISA_LLVM_LIBS:-}" "${LLVM_LIBDIR:-}"
        printf 'run %s %s\n' "$RUN_TIMEOUT" "$PWD"
        env | LC_ALL=C sort | grep -Ev "$STAGE0_RUN_CACHE_UNKEYED_ENV"
    } | elisa_sha256 | awk '{print $1}'
}

stage0_run_cache_get() {
    stage0_run_cache_enabled || return 1
    local entry
    entry="$(stage0_run_cache_dir)/$1"
    [[ -f "$entry.code" && ! -e "$entry.unstable" ]] || return 1
    local code
    code="$(cat "$entry.code" 2>/dev/null)" || return 1
    [[ "$code" =~ ^[0-9]{1,3}$ ]] || return 1
    touch "$entry.code" 2>/dev/null
    printf '%s\n' "$code"
}

stage0_run_cache_put() {
    stage0_run_cache_enabled || return 0
    local folder temporary
    folder="$(stage0_run_cache_dir)"
    [[ -e "$folder/$1.unstable" ]] && return 0
    mkdir -p "$folder" || return 0
    temporary="$(mktemp "$folder/.w.XXXXXX")" || return 0
    printf '%s\n' "$2" > "$temporary" && mv -f "$temporary" "$folder/$1.code" || rm -f "$temporary"
}

stage0_run_cache_mark_unstable() {
    stage0_run_cache_enabled || return 0
    local folder
    folder="$(stage0_run_cache_dir)"
    mkdir -p "$folder" && : > "$folder/$1.unstable" && rm -f "$folder/$1.code"
}
