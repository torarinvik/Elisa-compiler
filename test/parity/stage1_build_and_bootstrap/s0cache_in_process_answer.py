"""A Python caller gets the Stage0 answer cache's stored answers without starting tools/s0cache.

tools/s0cache_in_process.answer gives what the command gives from its store: the same exit
status, stdout and stderr, the -o artifact written, and the hit recorded. For a miss, or a call
the cache does not answer, it gives None and runs nothing, so the caller runs the command.

usage: s0cache_in_process_answer.py PATH_TO_S0CACHE
"""
import os
import pathlib
import subprocess
import sys
import tempfile

wrapper = pathlib.Path(sys.argv[1]).resolve()
sys.path.insert(0, str(wrapper.parent))
import s0cache_in_process  # noqa: E402

with tempfile.TemporaryDirectory(prefix="s0cache-in-process-") as temp:
    root = pathlib.Path(temp)
    calls = root / "calls"
    compiler = root / "fake-stage0"
    # Rejects a source named reject*.elisa with a diagnostic, accepts any other with a report on
    # stdout, writes -o when given one, and certifies itself as its only dependency.
    compiler.write_text(
        "#!/usr/bin/env python3\n"
        "import hashlib, json, os, pathlib, sys\n"
        "with open(os.environ['FAKE_CALLS'], 'a') as f: f.write('call\\n')\n"
        "solver = pathlib.Path(sys.argv[0]).resolve()\n"
        "digest = hashlib.sha256(solver.read_bytes()).hexdigest()\n"
        "cert = {'version': 3, 'pid': os.getpid(), 'dependencies': [{'path': str(solver), 'sha256': digest}]}\n"
        "pathlib.Path(os.environ['ELISACORE_CACHE_CERTIFICATE']).write_text(json.dumps(cert))\n"
        "source = sys.argv[-1]\n"
        "if '-o' in sys.argv:\n"
        "    pathlib.Path(sys.argv[sys.argv.index('-o') + 1]).write_text('// header of ' + source + '\\n')\n"
        "if os.path.basename(source).startswith('reject'):\n"
        "    sys.stderr.write(source + ':1:1: error: rejected\\n')\n"
        "    sys.exit(1)\n"
        "sys.stdout.write('report of ' + source + '\\n')\n"
    )
    compiler.chmod(0o755)
    env = {name: value for name, value in os.environ.items() if not name.startswith("ELISA")}
    env.update({
        "ELISA_S0_REAL": str(compiler), "ELISA_S0_CACHE_DIR": str(root / "cache"),
        "ELISA_S0_CACHE_STATS": str(root / "stats"), "REPO_ROOT": str(root),
        "PATH": os.pathsep.join(filter(None, ("/usr/bin", "/bin", os.environ.get("PATH", "")))),
        "FAKE_CALLS": str(calls),
    })
    os.environ.clear()
    os.environ.update(env)

    def command(*argv):
        result = subprocess.run([sys.executable, str(wrapper), *argv], env=env, capture_output=True, check=False)
        return result.returncode, result.stdout, result.stderr

    def compiles():
        return len(calls.read_text().splitlines()) if calls.exists() else 0

    def hits():
        stats = root / "stats"
        return [line for line in stats.read_text().splitlines() if line.startswith("hit")] if stats.exists() else []

    accepted, rejected = root / "accepted.elisa", root / "reject_me.elisa"
    for source in (accepted, rejected):
        source.write_text("def f() -> i64:\n    return 0\n")
    assert s0cache_in_process.serves(str(wrapper))
    assert not s0cache_in_process.serves(str(compiler))

    # A question never asked is a miss: no answer, and nothing runs.
    assert s0cache_in_process.answer(["-emit", "semantic", str(accepted)]) is None
    assert compiles() == 0, compiles()

    # Once the command has answered, the stored answer comes back the same, with nothing run.
    for source in (accepted, rejected):
        first = command("-emit", "semantic", str(source))
        before = compiles()
        assert s0cache_in_process.answer(["-emit", "semantic", str(source)]) == first, source
        assert command("-emit", "semantic", str(source)) == first, source
        assert compiles() == before, (source, compiles(), before)
    assert len(hits()) == 4, hits()

    # A stored -o artifact is written where this call names, as the command writes it.
    assert command("-emit", "header", "-o", str(root / "first.h"), str(accepted))[0] == 0
    answer = s0cache_in_process.answer(["-emit", "header", "-o", str(root / "second.h"), str(accepted)])
    assert answer is not None and answer[0] == 0, answer
    assert (root / "second.h").read_bytes() == (root / "first.h").read_bytes()

    # Calls the cache never answers give None: a mode it does not cache, a flag it passes on,
    # and the cache turned off.
    before = compiles()
    assert s0cache_in_process.answer(["-emit", "exe", str(accepted)]) is None
    assert s0cache_in_process.answer(["-emit", "semantic", "-I", str(root), str(accepted)]) is None
    os.environ["ELISA_S0_CACHE"] = "0"
    assert s0cache_in_process.answer(["-emit", "semantic", str(accepted)]) is None
    assert compiles() == before, compiles()

print("s0cache answers a Python caller from its store as the command does, and declines the rest")
