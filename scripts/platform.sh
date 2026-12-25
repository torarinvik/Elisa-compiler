# shellcheck shell=bash
# Host-platform facts for every build/test script, so link lines and tool paths need no
# per-script `uname` branch and no PATH shim (tools/linux_shim, kept only for old callers).
# Sourced, idempotent, safe under `set -euo pipefail`. Every value is a plain exported
# string (no arrays) so child scripts and generated helpers inherit it; expand the flag
# variables UNQUOTED so an empty value vanishes and a multi-flag value splits.
#
#   ELISA_HOST_OS            Darwin | Linux | Windows (MSYS2, Git Bash or Cygwin) | ...
#   ELISA_HOST_ARCH          aarch64 | x86_64: the machine the selected toolchain builds for
#   ELISA_LLVM_BIN_DIR       llvm-config --bindir   (clang, opt, llc, llvm-mc, wasm-ld ...)
#   LLVM_CONFIG              explicit $LLVM_CONFIG, else newest installed Homebrew LLVM on
#                            Darwin (required), else the newest installed (newest_llvm_config.sh)
#   ELISA_LLVM_LIBDIR        llvm-config --libdir
#   ELISA_LLVM_LIBS          what replaces `-lLLVM`: -lLLVM when libLLVM.{so,dylib} exists,
#                            else -lLLVM-<major>, else the static archives in one link group
#   ELISA_LD_DEAD_STRIP      -Wl,-dead_strip | -Wl,--gc-sections
#   ELISA_LD_STACK_512M      -Wl,-stack_size,0x20000000 on Darwin; empty elsewhere (GNU ld
#                            has no main-thread stack flag: the stack is `ulimit -s`)
#   ELISA_LINK_EXE_FLAGS     extra flags for every executable link. Linux: -no-pie (stage0
#                            and stage1 objects use absolute relocations), and -ldl for native
#                            loader introspection when the selected LLVM link recipe does not
#                            already provide it. No host lets a link leave a function out: the
#                            optional hooks the runtime calls (elisa_native_callback_*,
#                            elisa_profile_*) have weak definitions in the runtime object
#                            itself (build_runtime_object.sh).
#   ELISA_LD_ALLOW_UNDEFINED -Wl,-undefined,dynamic_lookup on Darwin, for test programs built
#                            from non-PIC objects; empty elsewhere
#   ELISA_SHARED_MODULE_FLAGS  -bundle -undefined dynamic_lookup | -shared -fPIC
#   ELISA_CXX_STDLIB         the C++ standard library a link with LLVM needs: -lstdc++ on Linux
#                            (the distributions build LLVM against it), else -lc++
#   ELISA_LD_SEARCH_PATHS_FIRST  -Wl,-search_paths_first on Darwin (resolve -l by directory
#                            order, as GNU ld always does); empty elsewhere
#   ELISA_BREW_BIN           /opt/homebrew/bin on Darwin when present, else empty
#   ELISA_PYTHON314_BIN / ELISA_PYTHON314_CONFIG / ELISA_PYTHON312_BIN / ELISA_PYTHON312_CONFIG
#   ELISA_TOOL_PYTHON        the interpreter that records and checks Stage1 provenance:
#                            ELISA_PYTHON314_BIN when executable, else python3. Never the
#                            caller's `python3`: a virtualenv changes it, and macOS's
#                            /usr/bin/python3 adds /usr/local/lib to LIBRARY_PATH and sets
#                            SDKROOT for its children, so the recorded linker probe would
#                            depend on who ran the compiler.
#   ELISA_NPROC              online CPU count
#   ELISA_FAST_CORES         fast cores of an Apple processor, else half the CPU count
#   elisa_export_host_predicates  exports ELISA_HOST_LINUX / ELISA_HOST_WINDOWS / ELISA_HOST_X86_64,
#                            the flags the self-hosted compiler reads its target predicates from
#   elisa_archive_objects OUT OBJ...  Windows' stand-in for a relocatable (-r) merge
#   elisa_sha256 [FILE...]   sha256sum-compatible output (stdin when no file)
#   elisa_snapshot_file FROM TO / elisa_snapshot_tree FROM TO  a private copy of a file or a
#                            folder, sharing storage where the file system can clone
if [[ -z "${ELISA_PLATFORM_SOURCED:-}" ]]; then
export ELISA_PLATFORM_SOURCED=1
ELISA_HOST_OS="${ELISA_HOST_OS:-$(uname -s)}"
# MSYS2, Git Bash and Cygwin name the kernel MINGW64_NT-..., MSYS_NT-... or CYGWIN_NT-...
case "$ELISA_HOST_OS" in MINGW*|MSYS*|CYGWIN*) ELISA_HOST_OS=Windows ;; esac
export ELISA_HOST_OS

if [[ "$ELISA_HOST_OS" == Darwin && -d /opt/homebrew/bin ]]; then
    export ELISA_BREW_BIN="${ELISA_BREW_BIN:-/opt/homebrew/bin}"
else
    export ELISA_BREW_BIN="${ELISA_BREW_BIN:-}"
fi

if [[ -z "${LLVM_CONFIG:-}" ]]; then
    if [[ "$ELISA_HOST_OS" == Darwin ]]; then
        # Homebrew's llvm formula tracks the newest installed release. Prefer it to an
        # older llvm-config that happens to appear earlier on PATH, and never trigger an
        # automatic formula update while resolving the toolchain.
        export HOMEBREW_NO_AUTO_UPDATE=1
        _ep_brew="$(command -v brew 2>/dev/null || true)"
        if [[ -z "$_ep_brew" ]]; then
            echo "Homebrew is required to select the newest LLVM on macOS; set LLVM_CONFIG explicitly to override" >&2
            return 2
        fi
        # The standard Homebrew installations maintain this symlink on upgrades.
        # Use it directly to avoid booting Ruby on every compiler invocation.
        case "$_ep_brew" in
            /opt/homebrew/bin/brew|/usr/local/bin/brew)
                _ep_llvm_prefix="${_ep_brew%/bin/brew}/opt/llvm"
                ;;
            *) _ep_llvm_prefix="" ;;
        esac
        if [[ -z "$_ep_llvm_prefix" || ! -x "$_ep_llvm_prefix/bin/llvm-config" ]]; then
            _ep_llvm_prefix="$("$_ep_brew" --prefix llvm 2>/dev/null || true)"
        fi
        if [[ ! -x "$_ep_llvm_prefix/bin/llvm-config" ]]; then
            echo "Homebrew LLVM is not installed; install it or set LLVM_CONFIG explicitly" >&2
            return 2
        fi
        LLVM_CONFIG="$_ep_llvm_prefix/bin/llvm-config"
    else
        # Always the newest LLVM installed, wherever it is: a plain or versioned
        # llvm-config on PATH, or Debian and Ubuntu's /usr/lib/llvm-<major>.
        LLVM_CONFIG="$(bash "${BASH_SOURCE[0]%/*}/host_environment/newest_llvm_config.sh")"
        [[ -n "$LLVM_CONFIG" ]] || LLVM_CONFIG="llvm-config"
    fi
    unset _ep_brew _ep_llvm_prefix
fi
export LLVM_CONFIG
# Prefer llvm-config's own directory when it is the toolchain bin dir (Homebrew's stable
# opt/llvm/bin rather than the versioned Cellar path --bindir prints).
if [[ -z "${ELISA_LLVM_BIN_DIR:-}" && "$LLVM_CONFIG" == */* && -x "${LLVM_CONFIG%/*}/clang" && -x "${LLVM_CONFIG%/*}/opt" ]]; then
    ELISA_LLVM_BIN_DIR="${LLVM_CONFIG%/*}"
fi
_ep_llvm_bindir="$("$LLVM_CONFIG" --bindir 2>/dev/null || true)"
_ep_llvm_libdir="$("$LLVM_CONFIG" --libdir 2>/dev/null || true)"
if [[ -z "${ELISA_LLVM_BIN_DIR:-}" && -z "$_ep_llvm_bindir" ]]; then
    echo "Unable to query LLVM bindir from $LLVM_CONFIG; set ELISA_LLVM_BIN_DIR explicitly" >&2
    return 2
fi
if [[ -z "${ELISA_LLVM_LIBDIR:-}" && -z "$_ep_llvm_libdir" ]]; then
    echo "Unable to query LLVM libdir from $LLVM_CONFIG; set ELISA_LLVM_LIBDIR explicitly" >&2
    return 2
fi
# The machine the selected toolchain builds for. MSYS2's own tools run emulated on Windows
# on ARM and report x86_64, so on Windows the toolchain's host target decides.
if [[ -z "${ELISA_HOST_ARCH:-}" ]]; then
    if [[ "$ELISA_HOST_OS" == Windows ]]; then
        _ep_host_target="$("$LLVM_CONFIG" --host-target 2>/dev/null || true)"
        ELISA_HOST_ARCH="${_ep_host_target%%-*}"
        unset _ep_host_target
    fi
    ELISA_HOST_ARCH="${ELISA_HOST_ARCH:-$(uname -m)}"
fi
case "$ELISA_HOST_ARCH" in arm64|ARM64) ELISA_HOST_ARCH=aarch64 ;; amd64|AMD64) ELISA_HOST_ARCH=x86_64 ;; esac
export ELISA_HOST_ARCH
export ELISA_LLVM_BIN_DIR="${ELISA_LLVM_BIN_DIR:-$_ep_llvm_bindir}"
export ELISA_LLVM_LIBDIR="${ELISA_LLVM_LIBDIR:-$_ep_llvm_libdir}"
# Keep bare host builds on the selected LLVM toolchain. Preserve a configured Linux shim
# first so it can translate the suite's Darwin-style linker flags before invoking that clang.
if [[ -n "${ELISA_TOOL_SHIM_DIR:-}" ]]; then
    case "$PATH" in
        "$ELISA_TOOL_SHIM_DIR:$ELISA_LLVM_BIN_DIR:"*) ;;
        *) PATH="$ELISA_TOOL_SHIM_DIR:$ELISA_LLVM_BIN_DIR:$PATH" ;;
    esac
else
    case "$PATH" in
        "$ELISA_LLVM_BIN_DIR:"*) ;;
        *) PATH="$ELISA_LLVM_BIN_DIR:$PATH" ;;
    esac
fi
export PATH

if [[ -z "${ELISA_LLVM_LIBS:-}" ]]; then
    _ep_major="$("$LLVM_CONFIG" --version 2>/dev/null | cut -d. -f1)"
    if compgen -G "$ELISA_LLVM_LIBDIR/libLLVM.dylib" >/dev/null || compgen -G "$ELISA_LLVM_LIBDIR/libLLVM.so" >/dev/null; then
        ELISA_LLVM_LIBS="-lLLVM"
    elif [[ -n "$_ep_major" ]] && { compgen -G "$ELISA_LLVM_LIBDIR/libLLVM-$_ep_major.so*" >/dev/null || compgen -G "$ELISA_LLVM_LIBDIR/libLLVM-$_ep_major.dll.a" >/dev/null; }; then
        ELISA_LLVM_LIBS="-lLLVM-$_ep_major"
    elif [[ "$ELISA_HOST_OS" != Darwin ]] && "$LLVM_CONFIG" --version >/dev/null 2>&1; then
        # Upstream release tarballs ship no libLLVM*.so: the static archives, one link group.
        ELISA_LLVM_LIBS="-L$ELISA_LLVM_LIBDIR -Wl,--start-group $("$LLVM_CONFIG" --libs --link-static) -Wl,--end-group $("$LLVM_CONFIG" --system-libs --link-static) -lstdc++ -lm"
    else
        ELISA_LLVM_LIBS="-lLLVM"
    fi
    unset _ep_major
fi
export ELISA_LLVM_LIBS
unset _ep_llvm_bindir _ep_llvm_libdir

export ELISA_CXX_STDLIB="-lc++"
[[ "$ELISA_HOST_OS" == Linux ]] && ELISA_CXX_STDLIB="-lstdc++"
export ELISA_LD_SEARCH_PATHS_FIRST=""
[[ "$ELISA_HOST_OS" == Darwin ]] && ELISA_LD_SEARCH_PATHS_FIRST="-Wl,-search_paths_first"
if [[ "$ELISA_HOST_OS" == Darwin ]]; then
    export ELISA_LD_DEAD_STRIP="-Wl,-dead_strip"
    export ELISA_LD_STACK_512M="-Wl,-stack_size,0x20000000"
    export ELISA_LINK_EXE_FLAGS=""
    export ELISA_LD_ALLOW_UNDEFINED="-Wl,-undefined,dynamic_lookup"
    export ELISA_SHARED_MODULE_FLAGS="-bundle -undefined dynamic_lookup"
elif [[ "$ELISA_HOST_OS" == Windows ]]; then
    # MinGW-style links through LLVM's lld. The main thread's stack is set in the image;
    # PE images resolve every symbol at link time, so nothing may stay undefined.
    export ELISA_LD_DEAD_STRIP="-Wl,--gc-sections"
    export ELISA_LD_STACK_512M="-Wl,--stack,0x20000000"
    export ELISA_LINK_EXE_FLAGS=""
    export ELISA_LD_ALLOW_UNDEFINED=""
    export ELISA_SHARED_MODULE_FLAGS="-shared"
else
    export ELISA_LD_DEAD_STRIP="-Wl,--gc-sections"
    export ELISA_LD_STACK_512M=""
    ELISA_LINK_EXE_FLAGS="-no-pie"
    if [[ "$ELISA_HOST_OS" == Linux && ! " $ELISA_LLVM_LIBS " =~ [[:space:]]-ldl([[:space:]]|$) ]]; then
        ELISA_LINK_EXE_FLAGS+=" -ldl"
    fi
    export ELISA_LINK_EXE_FLAGS
    export ELISA_LD_ALLOW_UNDEFINED=""
    export ELISA_SHARED_MODULE_FLAGS="-shared -fPIC"
fi

_ep_py() { # $1 = version: Homebrew's on Darwin, else whatever PATH has, else plain python3
    if [[ -n "$ELISA_BREW_BIN" && -x "$ELISA_BREW_BIN/python$1" ]]; then echo "$ELISA_BREW_BIN/python$1"
    else command -v "python$1" 2>/dev/null || command -v "python3${1#*[0-9]}" 2>/dev/null || echo "python$1"; fi
}
export ELISA_PYTHON314_BIN="${ELISA_PYTHON314_BIN:-$(_ep_py 3.14)}"
# The -config of an interpreter belongs next to that interpreter: a python3.X-config found
# separately on PATH (a pyenv shim, another install) may describe a different Python or none.
# Look beside the interpreter, then beside its resolved target, and only then search PATH.
_ep_py_config() { # $1 = version, $2 = the interpreter chosen for it
    local interpreter target
    interpreter="$(command -v "$2" 2>/dev/null || true)"
    if [[ -n "$interpreter" ]]; then
        target="$(cd -- "$(dirname -- "$interpreter")" && pwd -P)/$(basename -- "$interpreter")"
        while [[ -L "$target" ]]; do
            local link; link="$(readlink -- "$target")"
            [[ "$link" == /* ]] || link="$(dirname -- "$target")/$link"
            target="$link"
        done
        local directory
        for directory in "$(dirname -- "$interpreter")" "$(dirname -- "$target")"; do
            if [[ -x "$directory/python$1-config" ]]; then echo "$directory/python$1-config"; return; fi
        done
    fi
    _ep_py "$1-config"
}
export ELISA_PYTHON314_CONFIG="${ELISA_PYTHON314_CONFIG:-$(_ep_py_config 3.14 "$ELISA_PYTHON314_BIN")}"
export ELISA_PYTHON312_BIN="${ELISA_PYTHON312_BIN:-$(_ep_py 3.12)}"
export ELISA_PYTHON312_CONFIG="${ELISA_PYTHON312_CONFIG:-$(_ep_py_config 3.12 "$ELISA_PYTHON312_BIN")}"
unset -f _ep_py _ep_py_config
if [[ -z "${ELISA_TOOL_PYTHON:-}" ]]; then
    if [[ -x "$ELISA_PYTHON314_BIN" ]]; then ELISA_TOOL_PYTHON="$ELISA_PYTHON314_BIN"; else ELISA_TOOL_PYTHON=python3; fi
fi
export ELISA_TOOL_PYTHON

export ELISA_NPROC="${ELISA_NPROC:-$( (nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4) )}"
# The cores for work that decides how long a build takes: the fast ones where the system tells them
# (macOS on Apple silicon), else half of what `nproc` counts.
export ELISA_FAST_CORES="${ELISA_FAST_CORES:-$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo $(( ELISA_NPROC > 1 ? ELISA_NPROC / 2 : 1 )) )}"
fi

# macOS system Python can add linker settings before running the script.
# Pass their shell values separately, including the distinction between unset and empty.
elisa_stage1_provenance() {
    ELISA_PROVENANCE_LIBRARY_PATH_SET="${LIBRARY_PATH+x}" \
    ELISA_PROVENANCE_LIBRARY_PATH_VALUE="${LIBRARY_PATH-}" \
    ELISA_PROVENANCE_SDKROOT_SET="${SDKROOT+x}" \
    ELISA_PROVENANCE_SDKROOT_VALUE="${SDKROOT-}" \
        "$ELISA_TOOL_PYTHON" "${BASH_SOURCE[0]%/*}/stage1_provenance.py" "$@"
}

elisa_export_host_predicates() {
    if [[ "$ELISA_HOST_OS" == Linux ]]; then export ELISA_HOST_LINUX=1; fi
    if [[ "$ELISA_HOST_OS" == Windows ]]; then export ELISA_HOST_WINDOWS=1; fi
    if [[ "$ELISA_HOST_ARCH" == x86_64 ]]; then export ELISA_HOST_X86_64=1; fi
}

# COFF linkers have no relocatable (-r) output, so on Windows several objects become one
# linkable input as an archive, which every later link reads like a merged object.
elisa_archive_objects() {
    local output="$1"
    shift
    rm -f "$output"
    "$ELISA_LLVM_BIN_DIR/llvm-ar" rcs "$output" "$@"
}

# The processor a compiler and its runtime object are built for: the one ELISACORE_TARGET_CPU
# names, else a fixed one, so that two machines build the same product and either runs it.
# x86-64-v2 is what every x86-64 processor since about 2009 can do. `native` is this machine's
# own, for a product that never leaves it.
elisa_product_processor() {
    case "${ELISACORE_TARGET_CPU:-}" in
        [Nn][Aa][Tt][Ii][Vv][Ee]|[Hh][Oo][Ss][Tt]) echo native ;;
        ?*) printf '%s\n' "$ELISACORE_TARGET_CPU" ;;
        *)
            case "$ELISA_HOST_OS-$ELISA_HOST_ARCH" in
                Linux-x86_64) echo x86-64-v2 ;;
                Linux-aarch64) echo generic ;;
                *) echo native ;;
            esac
            ;;
    esac
}

elisa_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

# Copies file $1 to $2 as a private snapshot that later writes to $1 cannot change,
# sharing its storage where the filesystem can.
elisa_snapshot_file() {
    case "$ELISA_HOST_OS" in
        Darwin) cp -c "$1" "$2" 2>/dev/null || cp "$1" "$2" ;;
        Linux) cp --reflink=auto "$1" "$2" ;;
        *) cp "$1" "$2" ;;
    esac
}

# Copies folder $1 to $2, which must not exist, as elisa_snapshot_file copies a file. A clone
# keeps each file's modification time; a plain copy gives it the time of the copy.
elisa_snapshot_tree() {
    case "$ELISA_HOST_OS" in
        Darwin) cp -cR "$1" "$2" ;;
        Linux) cp -R --reflink=auto "$1" "$2" ;;
        *) cp -R "$1" "$2" ;;
    esac
}

# Runs a command $1 steps lower in priority than this shell: work that should take only the
# cores other work leaves idle. On macOS it also runs under the utility QoS clamp, which keeps
# it from taking a performance core that work at the default QoS wants; niceness alone does not.
elisa_lower_priority() {
    local niceness="$1"; shift
    case "$ELISA_HOST_OS" in
        Darwin) taskpolicy -c utility nice -n "$niceness" "$@" ;;
        *) nice -n "$niceness" "$@" ;;
    esac
}
