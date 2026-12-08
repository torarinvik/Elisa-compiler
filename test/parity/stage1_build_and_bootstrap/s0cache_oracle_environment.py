"""The Stage0 answer cache keeps the gate's bookkeeping out of the oracle's environment.

Stage0 keys its analysis cache on its ELISA variables, so a per-run statistics file or a per-check
job share reaching it would make every run analyse from scratch. A compile request, answered or
passed through, and a test run must reach the oracle without them; a request that links and runs
a program keeps them.

usage: s0cache_oracle_environment.py PATH_TO_S0CACHE
"""
import os
import pathlib
import subprocess
import sys
import tempfile

wrapper = pathlib.Path(sys.argv[1])
harness = {
    "ELISA_GATE_SHARD": "3/8", "ELISA_GATE_TREE_HASH": "tree", "ELISA_JOBS": "5",
    "ELISA_INTERNAL_JOBS": "2", "ELISA_NPROC": "80", "ELISA_REMOTE_ROOT": "/remote",
    "ELISA_FAST_CHECK_MAX_SECONDS": "100000",
}

with tempfile.TemporaryDirectory(prefix="s0cache-oracle-environment-") as temp:
    root = pathlib.Path(temp)
    seen = root / "seen"
    compiler = root / "fake-stage0"
    compiler.write_text(
        "#!/usr/bin/env python3\n"
        "import os, sys\n"
        "names = sorted(name for name in os.environ if name.startswith('ELISA'))\n"
        "with open(os.environ['FAKE_SEEN'], 'a') as f: f.write(' '.join(names) + '\\n')\n"
        "sys.exit(1)\n"
    )
    compiler.chmod(0o755)
    source = root / "input.elisa"
    source.write_text("def main() -> i64:\n    return 0\n")
    env = {name: value for name, value in os.environ.items() if not name.startswith("ELISA")}
    env.update(harness)
    env.update({
        "ELISA_S0_REAL": str(compiler), "ELISA_S0_CACHE_DIR": str(root / "cache"),
        "ELISA_S0_CACHE_STATS": str(root / "stats"), "ELISA_SMT_RLIMIT": "1000",
        "REPO_ROOT": str(root), "FAKE_SEEN": str(seen),
    })

    def oracle_saw(*arguments):
        """The ELISA variables the fake oracle saw for one request through the wrapper."""
        before = seen.read_text().splitlines() if seen.exists() else []
        subprocess.run([sys.executable, str(wrapper), *arguments, str(source)], env=env, check=False)
        lines = seen.read_text().splitlines()
        assert len(lines) == len(before) + 1, f"the oracle did not run for {arguments}"
        return set(lines[-1].split())

    harness_names = set(harness) | {"ELISA_S0_REAL", "ELISA_S0_CACHE_DIR", "ELISA_S0_CACHE_STATS"}
    # A question the cache may answer, and an object compile it passes through for want of an
    # explicit codegen job count: both reach the oracle without the bookkeeping.
    for arguments in (("-emit", "tokens"), ("-emit", "obj", "-o", str(root / "out.o"))):
        names = oracle_saw(*arguments)
        assert not names & harness_names, f"{arguments} passed {sorted(names & harness_names)}"
        assert "ELISA_SMT_RLIMIT" in names, f"{arguments} dropped a variable Stage0 reads"
    names = oracle_saw("-emit", "test")
    assert not names & harness_names, f"a test run passed {sorted(names & harness_names)}"
    # Running an arbitrary program, which may read anything, keeps the environment unchanged.
    names = oracle_saw("-emit", "exe", "-run")
    assert harness_names <= names, f"a run lost {sorted(harness_names - names)}"

print("s0cache keeps the gate's bookkeeping out of Stage0's compiles")
