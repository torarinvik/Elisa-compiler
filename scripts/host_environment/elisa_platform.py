"""Python twin of scripts/platform.sh: the host link flags and LLVM paths.

Values come from the environment scripts/platform.sh exports when a shell driver sourced it,
else they are derived the same way here, so a Python harness run on its own still links on
macOS (ld64) and Linux (GNU ld) without tools/linux_shim.
"""
from __future__ import annotations

import glob
import os
import shutil
import subprocess
import sys

DARWIN = sys.platform == "darwin"
LINUX = sys.platform.startswith("linux")
HERE = os.path.dirname(os.path.abspath(__file__))


def _llvm_config() -> str:
    env = os.environ.get("LLVM_CONFIG")
    if env:
        return env
    if DARWIN:
        # Match platform.sh: don't let an older llvm-config earlier on PATH override
        # Homebrew's current LLVM formula. The brew prefix query is read-only and must
        # not trigger a formula update while resolving the compiler toolchain.
        brew = shutil.which("brew")
        if not brew:
            raise RuntimeError(
                "Homebrew is required to select LLVM on macOS; set LLVM_CONFIG to override"
            )
        brew_env = os.environ.copy()
        brew_env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        result = subprocess.run(
            [brew, "--prefix", "llvm"], capture_output=True, text=True, env=brew_env
        )
        if result.returncode != 0:
            raise RuntimeError(
                "Homebrew LLVM is not installed; set LLVM_CONFIG to override"
            )
        candidate = os.path.join(result.stdout.strip(), "bin", "llvm-config")
        if not os.access(candidate, os.X_OK):
            raise RuntimeError(
                "Homebrew LLVM is missing llvm-config; set LLVM_CONFIG to override"
            )
        return candidate
    # Match platform.sh: the newest LLVM installed anywhere, including Debian and Ubuntu's
    # /usr/lib/llvm-<major>, which puts no plain llvm-config on PATH.
    newest = subprocess.run(
        ["bash", os.path.join(HERE, "newest_llvm_config.sh")], capture_output=True, text=True
    ).stdout.strip()
    return newest or shutil.which("llvm-config") or "llvm-config"


LLVM_CONFIG = _llvm_config()


def _query(flag: str, fallback: str, *more_flags: str) -> str:
    try:
        return subprocess.run([LLVM_CONFIG, flag, *more_flags], capture_output=True, text=True,
                              check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return fallback


def _env(name: str, default) -> str:
    value = os.environ.get(name)
    return value if value is not None else (default() if callable(default) else default)


LLVM_LIBDIR = _env("ELISA_LLVM_LIBDIR", lambda: _query("--libdir", ""))
LLVM_BIN_DIR = _env("ELISA_LLVM_BIN_DIR", lambda: _query("--bindir", ""))
if not LLVM_LIBDIR or not LLVM_BIN_DIR:
    raise RuntimeError(f"could not read LLVM bin/lib directories from {LLVM_CONFIG}; set ELISA_LLVM_BIN_DIR and ELISA_LLVM_LIBDIR to override")
LLVM_CLANG = os.environ.get("ELISA_CLANG") or os.path.join(LLVM_BIN_DIR, "clang")


def _llvm_libs() -> str:
    """What replaces `-lLLVM`, chosen as platform.sh chooses ELISA_LLVM_LIBS."""
    major = _query("--version", "").split(".")[0]
    if glob.glob(os.path.join(LLVM_LIBDIR, "libLLVM.dylib")) or glob.glob(os.path.join(LLVM_LIBDIR, "libLLVM.so")):
        return "-lLLVM"
    if major and (glob.glob(os.path.join(LLVM_LIBDIR, f"libLLVM-{major}.so*"))
                  or glob.glob(os.path.join(LLVM_LIBDIR, f"libLLVM-{major}.dll.a"))):
        return f"-lLLVM-{major}"
    if not DARWIN and major:
        # Upstream release tarballs ship no libLLVM*.so: the static archives, one link group.
        return " ".join([f"-L{LLVM_LIBDIR}", "-Wl,--start-group", _query("--libs", "", "--link-static"),
                         "-Wl,--end-group", _query("--system-libs", "", "--link-static"), "-lstdc++", "-lm"])
    return "-lLLVM"


LLVM_LIBS = _env("ELISA_LLVM_LIBS", _llvm_libs).split()


def _link_exe_flags() -> str:
    """Extra flags for every executable link, as platform.sh sets ELISA_LINK_EXE_FLAGS."""
    if DARWIN:
        return ""
    if sys.platform == "win32":
        return ""
    flags = "-no-pie -Wl,--unresolved-symbols=ignore-all"
    if LINUX and "-ldl" not in LLVM_LIBS:
        flags += " -ldl"
    return flags


LD_DEAD_STRIP = _env("ELISA_LD_DEAD_STRIP", "-Wl,-dead_strip" if DARWIN else "-Wl,--gc-sections").split()
LINK_EXE_FLAGS = _env("ELISA_LINK_EXE_FLAGS", _link_exe_flags).split()
# Every executable link: dead-strip/gc-sections plus the host's exe flags.
EXE_LINK = LD_DEAD_STRIP + LINK_EXE_FLAGS
