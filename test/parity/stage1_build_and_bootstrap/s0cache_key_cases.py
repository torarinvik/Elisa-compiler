"""Prove the Stage0 cache key is complete: every input that can change Stage0's answer must
turn a hit into a miss, and the store must stay within its size limit.

A fake Stage0 counts its calls, so "miss" means "the fake ran again". Each case changes one
input and asserts exactly one extra call.

Usage: python3 s0cache_key_cases.py <path to tools/s0cache>
"""
import hashlib
import json
import os
import pathlib
import subprocess
import sys
import tempfile

WRAPPER = pathlib.Path(sys.argv[1]).resolve()

FAKE_STAGE0 = """#!/usr/bin/env python3
import hashlib, json, os, pathlib, sys
with open(os.environ["FAKE_CALLS"], "a") as calls:
    calls.write("call\\n")
certificate = os.environ.get("ELISACORE_CACHE_CERTIFICATE")
if certificate:
    me = pathlib.Path(sys.argv[0]).resolve()
    digest = hashlib.sha256(me.read_bytes()).hexdigest()
    pathlib.Path(certificate).write_text(json.dumps({
        "version": 3, "pid": os.getpid(),
        "dependencies": [{"path": str(me), "sha256": digest}]}))
source = sys.argv[-1]
sys.stdout.write("answer %s for %s\\n" % (os.environ.get("FAKE_VERSION", "1"), source))
sys.stderr.write("%s:1:1: note\\n" % source)
if "-o" in sys.argv:
    pathlib.Path(sys.argv[sys.argv.index("-o") + 1]).write_text("artifact of %s\\n" % source)
"""


def build_fake_core(root):
    """A fake Elisa-core module: compiler/go.mod, compiler/bin/elisac, its std folder."""
    compiler = root / "core" / "compiler"
    (compiler / "bin").mkdir(parents=True)
    (compiler / "runtime" / "elisacore_std").mkdir(parents=True)
    (compiler / "go.mod").write_text("module elisacore\n")
    (compiler / "runtime" / "elisacore_std" / "arena.elisa").write_text("# std v1\n")
    binary = compiler / "bin" / "elisac"
    binary.write_text(FAKE_STAGE0)
    binary.chmod(0o755)
    return compiler, binary


class Harness:
    def __init__(self, root, binary):
        self.calls = root / "calls"
        self.env = {
            "PATH": "/usr/bin:/bin",
            "HOME": os.environ.get("HOME", str(root)),
            "ELISA_S0_REAL": str(binary),
            "ELISA_S0_CACHE": "1",
            "ELISA_S0_CACHE_DIR": str(root / "store"),
            "REPO_ROOT": str(root),
            "FAKE_CALLS": str(self.calls),
            "ELISACORE_RETAINED_SERVER": "",
        }

    def count(self):
        return len(self.calls.read_text().splitlines()) if self.calls.exists() else 0

    def run(self, *arguments, cwd=None, **extra_env):
        env = dict(self.env, **extra_env)
        return subprocess.run([sys.executable, str(WRAPPER), *arguments], env=env, cwd=cwd,
                              capture_output=True, check=False)

    def expect(self, label, extra_calls, *arguments, **options):
        before = self.count()
        result = self.run(*arguments, **options)
        assert result.returncode == 0, (label, result.stderr)
        made = self.count() - before
        assert made == extra_calls, "%s: expected %d Stage0 call(s), saw %d" % (label, extra_calls, made)
        return result


def main():
    with tempfile.TemporaryDirectory(prefix="s0cache-key-") as temporary:
        root = pathlib.Path(temporary).resolve()
        compiler, binary = build_fake_core(root)
        project = root / "project"
        (project / "lib").mkdir(parents=True)
        main_source = project / "main.elisa"
        included = project / "lib" / "helper.elisa"
        main_source.write_text('include "lib/helper.elisa"\ndef main() -> i32:\n    return 0\n')
        included.write_text("def helper() -> i32:\n    return 1\n")
        harness = Harness(root, binary)
        source = str(main_source)

        first = harness.expect("cold call", 1, "-emit", "doc", source)
        warm = harness.expect("same question", 0, "-emit", "doc", source)
        assert (first.stdout, first.stderr) == (warm.stdout, warm.stderr), "hit replayed a different answer"

        included.write_text("def helper() -> i32:\n    return 2\n")
        harness.expect("edited include", 1, "-emit", "doc", source)
        harness.expect("edited include, warm", 0, "-emit", "doc", source)

        harness.expect("changed flag", 1, "-emit", "doc", "-Wnever-leak=strict", source)
        harness.expect("changed emit kind", 1, "-emit", "fmt", source)
        for report in ("tests", "benches", "fixtures"):
            harness.expect("annotated-function report " + report, 1, "-emit", report, source)
            harness.expect("annotated-function report " + report + ", warm", 0, "-emit", report, source)

        binary.write_text(FAKE_STAGE0 + "# rebuilt\n")
        harness.expect("changed Stage0 binary", 1, "-emit", "doc", source)

        std_file = compiler / "runtime" / "elisacore_std" / "arena.elisa"
        std_file.write_text("# std v2\n")
        harness.expect("changed standard library", 1, "-emit", "doc", source)
        (compiler / "runtime" / "elisacore_std" / "new_module.elisa").write_text("# new\n")
        harness.expect("added standard library file", 1, "-emit", "doc", source)

        harness.expect("changed keyed environment", 1, "-emit", "doc", source,
                       ELISACORE_FORCE_CONTRACTS="1")

        relative = harness.expect("relative spelling", 1, "-emit", "doc", "main.elisa", cwd=project)
        assert b"main.elisa:1:1" in relative.stderr and source.encode() not in relative.stderr
        harness.expect("relative spelling, warm", 0, "-emit", "doc", "main.elisa", cwd=project)
        other = harness.expect("relative spelling from another directory", 1,
                               "-emit", "doc", "project/main.elisa", cwd=root)
        assert b"project/main.elisa:1:1" in other.stderr, "a relative spelling replayed another's diagnostics"

        before = harness.count()
        routed = harness.run("-emit", "doc", source, ELISACORE_RETAINED_SERVER="/tmp/a-socket")
        assert harness.count() == before + 1 and routed.returncode == 0, "a retained-server call was served"

        output = project / "out.doc"
        harness.expect("output file", 1, "-emit", "doc", "-o", str(output), source)
        output.unlink()
        harness.expect("output path is normalised", 0, "-emit", "doc", "-o", str(project / "other.doc"), source)

        store = root / "store"
        entries = [path for shard in store.iterdir() if len(shard.name) == 2 for path in shard.iterdir()]
        assert entries, "nothing was stored"
        (store / "last-sweep").unlink(missing_ok=True)
        # One megabyte is far above these entries; a 1 MB cap with padding forces eviction.
        padding = entries[0] / "padding"
        padding.write_bytes(b"x" * (2 << 20))
        harness.expect("eviction trigger", 1, "-emit", "tokens", source, ELISA_S0_CACHE_MAX_MB="1")
        assert not entries[0].exists(), "the oversized, least recently used entry was not evicted"
        print("s0cache key cases OK")


main()
