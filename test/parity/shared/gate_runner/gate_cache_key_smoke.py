#!/usr/bin/env python3
"""Check parity result caching against environment and tool replacement, and failure resume."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[4]
RUN_ALL = ROOT / "test/parity/run_all.sh"
CACHE_DIR = ROOT / "build/.gate-cache"
TREE_HASH = ROOT / "test/parity/shared/gate_runner/gate_tree_hash.py"
FINGERPRINT = ROOT / "scripts/host_environment/gate_toolchain_fingerprint.py"
sys.path.insert(0, str(FINGERPRINT.parent))
from macho_load_commands import MachOError, load_commands  # noqa: E402
LIBRARY_COMMANDS = {"LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB",
                    "LC_LAZY_LOAD_DYLIB", "LC_LOAD_UPWARD_DYLIB"}


def bounded(command: list[str]) -> list[str]:
    timeout = shutil.which("gtimeout")
    if timeout:
        return [timeout, "-k", "1s", "29s", *command]
    timeout = shutil.which("timeout")
    if timeout:
        return [timeout, "29s", *command]
    raise RuntimeError("gate cache smoke requires gtimeout or timeout")


def run_check(result_dir: Path, name: str, check: Path, env: dict[str, str]) -> str:
    result = subprocess.run(
        bounded(["bash", str(RUN_ALL), "--exec-one", str(result_dir), name, str(check)]),
        cwd=ROOT,
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode:
        raise AssertionError(f"run_all exited {result.returncode}: {result.stderr}")
    return result.stdout


def tree_hash(root: Path, core: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        bounded([sys.executable, str(TREE_HASH), str(root)]),
        env=os.environ | {"ELISA_CORE": str(core)},
        capture_output=True,
        text=True,
        check=False,
    )


def check_tree_links() -> None:
    """A link to a file inside the tree is an input; other links disable the cache. A folder
    the checkout lacks is hashed as absent."""
    core = Path(os.environ.get("ELISA_CORE") or ROOT / "../../Go projects/Elisa-core")
    if tree_hash(ROOT, core).returncode:
        raise AssertionError("this checkout cannot be fingerprinted, so every gate runs uncached")
    with tempfile.TemporaryDirectory(prefix="elisa-gate-tree-smoke-") as temporary:
        root = Path(temporary) / "tree"
        fake_core = Path(temporary) / "core"
        for top in ("test", "scripts", "elisacore_std", "src", "tools"):
            (root / top).mkdir(parents=True)
        for top in ("src", "test", "vendor", "runtime/elisacore_std"):
            (fake_core / "compiler" / top).mkdir(parents=True)
        for name in ("go.mod", "go.sum"):
            (fake_core / "compiler" / name).write_text(name)
        with_vendor = tree_hash(root, fake_core)
        (fake_core / "compiler/vendor").rmdir()
        without_vendor = tree_hash(root, fake_core)
        (fake_core / "compiler/vendor").mkdir()
        if without_vendor.returncode:
            raise AssertionError("an Elisa-core without vendor/ disabled the result cache")
        if with_vendor.stdout == without_vendor.stdout:
            raise AssertionError("removing vendor/ left the tree hash unchanged")
        (root / "tools/a").write_text("a")
        (root / "tools/b").write_text("b")
        link = root / "tools/link"
        link.symlink_to("a")
        first = tree_hash(root, fake_core)
        link.unlink()
        link.symlink_to("b")
        retargeted = tree_hash(root, fake_core)
        link.unlink()
        (Path(temporary) / "outside").write_text("outside")
        link.symlink_to("../../outside")
        leaving = tree_hash(root, fake_core)
        link.unlink()
        (root / "tools/directory").mkdir()
        link.symlink_to("directory")
        directory = tree_hash(root, fake_core)
        if first.returncode or retargeted.returncode:
            raise AssertionError("a link inside the tree disabled the result cache")
        if first.stdout == retargeted.stdout:
            raise AssertionError("retargeting a link left the tree hash unchanged")
        if leaving.returncode == 0:
            raise AssertionError("a link leaving the tree was fingerprinted")
        # The walk does not follow directory links, so their contents are unseen: refuse.
        if directory.returncode != 1 or directory.stderr:
            raise AssertionError(f"a link to a directory did not cleanly disable the cache: {directory.stderr}")


def fingerprint(env: dict[str, str]) -> str:
    result = subprocess.run(
        bounded([sys.executable, str(FINGERPRINT)]), env=env, capture_output=True, text=True, check=False
    )
    if result.returncode:
        raise AssertionError(f"toolchain fingerprint failed: {result.stderr}")
    return result.stdout.strip()


def check_bookkeeping_env(env: dict[str, str], temp: Path) -> None:
    """The gate's own bookkeeping variables must not rotate every key between runs."""
    base = fingerprint(env)
    bookkeeping = fingerprint(env | {"ELISA_S0_CACHE_STATS": str(temp / "stats"), "ELISA_GATE_RESUME": "1",
                                     "ELISA_GATE_REPORTER_STATUS": str(temp / "reporter" / "status")})
    if base != bookkeeping:
        raise AssertionError("a per-run bookkeeping variable changed the toolchain fingerprint")
    if base == fingerprint(env | {"ELISA_SOME_SETTING": "1"}):
        raise AssertionError("an ordinary ELISA_ setting did not change the toolchain fingerprint")


def otool_load_commands(path: str) -> tuple[list[str], list[str]]:
    """The run paths and loaded libraries `otool -l` prints for PATH, each once: given a
    universal file with no slice for this host, otool prints every slice."""
    printed = subprocess.run(["otool", "-l", path], capture_output=True, text=True, check=True).stdout
    run_paths, libraries, command = [], [], ""
    for line in printed.splitlines():
        field, _, value = line.strip().partition(" ")
        if field == "cmd":
            command = value
        elif field == "path" and command == "LC_RPATH":
            run_paths.append(value.rsplit(" (offset ", 1)[0])
        elif field == "name" and command in LIBRARY_COMMANDS:
            libraries.append(value.rsplit(" (offset ", 1)[0])
    return list(dict.fromkeys(run_paths)), list(dict.fromkeys(libraries))


def build_linked_tool(temp: Path, library_value: int) -> Path:
    """A universal tool that loads a library of its own through a run path: the shape whose
    library the fingerprint must find through LC_RPATH. Returns the tool's path."""
    folder = temp / "linked"
    folder.mkdir(exist_ok=True)
    (folder / "library.c").write_text(f"int library_value(void) {{ return {library_value}; }}\n")
    (folder / "tool.c").write_text("int library_value(void);\nint main(void) { return library_value(); }\n")
    architectures = ["-arch", "arm64", "-arch", "x86_64"]
    subprocess.run(["cc", *architectures, "-dynamiclib", "-o", str(folder / "liblinked.dylib"),
                    "-install_name", "@rpath/liblinked.dylib", str(folder / "library.c")], check=True)
    subprocess.run(["cc", *architectures, "-o", str(folder / "tool"), str(folder / "tool.c"),
                    "-L", str(folder), "-llinked", "-Wl,-rpath,@loader_path"], check=True)
    return folder / "tool"


def check_macho_reader(temp: Path, env: dict[str, str]) -> None:
    """The fingerprint reads each tool's libraries from its load commands itself: it must find
    what otool finds, in a universal file as in a thin one, follow a run path to a library
    and key on it, and refuse a truncated file."""
    if sys.platform != "darwin":
        return
    tool = build_linked_tool(temp, 1)
    images = [str(tool), str(tool.parent / "liblinked.dylib"), os.path.realpath(sys.executable), "/bin/bash"]
    for image in images:
        if load_commands(image) != otool_load_commands(image):
            raise AssertionError(f"the load commands read from {image} differ from otool's")
    if load_commands(str(tool)) != (["@loader_path"], ["@rpath/liblinked.dylib", "/usr/lib/libSystem.B.dylib"]):
        raise AssertionError(f"the test tool's load commands read as {load_commands(str(tool))}")
    with_tool = env | {"ELISA_LINKED_TOOL": str(tool)}
    before = fingerprint(with_tool)
    build_linked_tool(temp, 2)
    if fingerprint(with_tool) == before:
        raise AssertionError("replacing a library a tool loads through its run path left the fingerprint unchanged")
    truncated = temp / "truncated"
    truncated.write_bytes(Path("/bin/bash").read_bytes()[:20000])
    try:
        load_commands(str(truncated))
    except MachOError:
        return
    raise AssertionError("a truncated Mach-O file was read as if whole")


def main() -> None:
    check_tree_links()
    with tempfile.TemporaryDirectory(prefix="elisa-gate-cache-smoke-") as temporary:
        temp = Path(temporary)
        # Fingerprint only the tools this synthetic check can use. Hashing the
        # full developer toolchain for each case competes with live gate jobs.
        tools = temp / "bin"
        tools.mkdir()
        commands = ["bash", "cat", "cp", "dirname", "head", "mkdir", "nice", "rm", "sed", "tail", "tr"]
        for command in commands:
            executable = shutil.which(command)
            if executable is None:
                raise RuntimeError(f"missing gate cache smoke tool: {command}")
            (tools / command).symlink_to(Path(executable).resolve())
        (tools / "python3").symlink_to(Path(sys.executable).resolve())
        env = {
            "PATH": str(tools),
            "ELISA_GATE_TREE_HASH": "fixed-test-tree",
            "ELISA_GATE_BINS_HASH": "fixed-test-binaries",
        }
        check_bookkeeping_env(env, temp)
        check_macho_reader(temp, env)
        result_dir = temp / "results"
        result_dir.mkdir()
        check = temp / "check.sh"
        check.write_text('#!/usr/bin/env bash\n"$Z3"\n')
        check.chmod(0o700)
        names = (f"gate_env_{os.getpid()}", f"gate_binary_{os.getpid()}", f"gate_resume_{os.getpid()}")
        cache_files = [CACHE_DIR / f"{name}{suffix}" for name in names for suffix in ("", ".fail", ".fail.log")]
        try:
            first = run_check(result_dir, names[0], check, env | {"Z3": "/usr/bin/true"})
            repeated = run_check(result_dir, names[0], check, env | {"Z3": "/usr/bin/true"})
            changed_env = run_check(result_dir, names[0], check, env | {"Z3": "/usr/bin/false"})
            if "(cached)" in first or "(cached)" not in repeated:
                raise AssertionError("identical environment did not reuse the successful result")
            if "(cached)" in changed_env or "FAIL" not in changed_env:
                raise AssertionError("changing the selected solver environment reused a stale result")

            tool = temp / "selected-tool"
            tool.write_text("#!/usr/bin/env bash\nexit 0\n")
            tool.chmod(0o700)
            first_tool = run_check(result_dir, names[1], check, env | {"Z3": str(tool)})
            same_tool = run_check(result_dir, names[1], check, env | {"Z3": str(tool)})
            tool.write_text("#!/usr/bin/env bash\nexit 1\n")
            tool.chmod(0o700)
            replaced_tool = run_check(result_dir, names[1], check, env | {"Z3": str(tool)})
            if "(cached)" in first_tool or "(cached)" not in same_tool:
                raise AssertionError("identical selected tool did not reuse the successful result")
            if "(cached)" in replaced_tool or "FAIL" not in replaced_tool:
                raise AssertionError("in-place tool replacement reused a stale result")

            failing = env | {"Z3": "/usr/bin/false"}
            resume = {"ELISA_GATE_RESUME": "1"}
            first_failure = run_check(result_dir, names[2], check, failing)
            replayed = run_check(result_dir, names[2], check, failing | resume)
            rerun = run_check(result_dir, names[2], check, failing)
            if "FAIL" not in first_failure or "(cached failure)" in first_failure:
                raise AssertionError("a first failure was not measured")
            if "FAIL" not in replayed or "(cached failure)" not in replayed:
                raise AssertionError("ELISA_GATE_RESUME=1 did not replay an unchanged failure")
            if "(cached failure)" in rerun:
                raise AssertionError("a failure was replayed without ELISA_GATE_RESUME=1")
            result_file = result_dir / f"{names[2]}.result"
            replayed = run_check(result_dir, names[2], check, failing | resume)
            if not result_file.read_text().startswith("FAIL\t"):
                raise AssertionError("a replayed failure did not record a FAIL result")
            fixed = run_check(result_dir, names[2], check, env | {"Z3": "/usr/bin/true"} | resume)
            if "FAIL" in fixed or "(cached" in fixed:
                raise AssertionError("a changed input replayed a stale failure")
            if (CACHE_DIR / f"{names[2]}.fail").exists():
                raise AssertionError("a pass left its stale failure record behind")
        finally:
            for cache_file in cache_files:
                cache_file.unlink(missing_ok=True)

    print("gate_cache_key_smoke OK: unchanged inputs hit; environment and tool changes miss; failures resume; tree links hash; bookkeeping variables keep keys; load commands read as otool reads them")


if __name__ == "__main__":
    main()
