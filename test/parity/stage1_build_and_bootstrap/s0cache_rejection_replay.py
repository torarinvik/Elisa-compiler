"""The Stage0 answer cache replays a rejection that names an output file only when that is safe.

A rejection is stored when the compile found nothing at its output path and left nothing there,
and it is replayed only while the caller's output path is empty too, so the replay leaves the
path exactly as the compile would. A rejection that found or left a file is asked again.

usage: s0cache_rejection_replay.py PATH_TO_S0CACHE
"""
import os
import pathlib
import subprocess
import sys
import tempfile

wrapper = pathlib.Path(sys.argv[1])

with tempfile.TemporaryDirectory(prefix="s0cache-rejection-replay-") as temp:
    root = pathlib.Path(temp)
    calls = root / "calls"
    compiler = root / "fake-stage0"
    # Rejects every source with one diagnostic, certifying itself as the only dependency.
    # FAKE_LEAVE_OUTPUT makes it write its output file before it rejects.
    compiler.write_text(
        "#!/usr/bin/env python3\n"
        "import hashlib, json, os, pathlib, sys\n"
        "with open(os.environ['FAKE_CALLS'], 'a') as f: f.write('call\\n')\n"
        "solver = pathlib.Path(sys.argv[0]).resolve()\n"
        "digest = hashlib.sha256(solver.read_bytes()).hexdigest()\n"
        "cert = {'version': 3, 'pid': os.getpid(), 'dependencies': [{'path': str(solver), 'sha256': digest}]}\n"
        "pathlib.Path(os.environ['ELISACORE_CACHE_CERTIFICATE']).write_text(json.dumps(cert))\n"
        "if os.environ.get('FAKE_LEAVE_OUTPUT') == '1':\n"
        "    pathlib.Path(sys.argv[sys.argv.index('-o') + 1]).write_bytes(b'partial')\n"
        "sys.stderr.write(sys.argv[-1] + ':1:1: error: rejected\\n')\n"
        "sys.exit(1)\n"
    )
    compiler.chmod(0o755)
    env = {name: value for name, value in os.environ.items() if not name.startswith("ELISA")}
    env.update({
        "ELISA_S0_REAL": str(compiler), "ELISA_S0_CACHE_DIR": str(root / "cache"),
        "ELISACORE_CODEGEN_JOBS": "1", "ELISA_LD": "", "REPO_ROOT": str(root),
        "PATH": os.pathsep.join(filter(None, ("/usr/bin", "/bin", os.environ.get("PATH", "")))),
        "FAKE_CALLS": str(calls),
    })

    def compile_to(source, output, **extra):
        """Exit status and diagnostics of one rejected compile through the wrapper."""
        result = subprocess.run(
            [sys.executable, str(wrapper), "-emit", "header", "-o", str(output), str(source)],
            env={**env, **extra}, capture_output=True, check=False)
        return result.returncode, result.stderr.decode()

    def compiles():
        return len(calls.read_text().splitlines()) if calls.exists() else 0

    source = root / "rejected.elisa"
    source.write_text("def rejected() -> i64:\n    return 0\n")
    first = compile_to(source, root / "first.h")
    assert first == (1, f"{source}:1:1: error: rejected\n"), first
    # Nothing was at the output path before or after, so the same question is answered from
    # the cache, with the same diagnostics, and the new output path stays empty.
    again = compile_to(source, root / "second.h")
    assert again == first and compiles() == 1, f"a clean rejection was not replayed: {again}, {compiles()} compiles"
    assert not (root / "second.h").exists(), "a replayed rejection created its output file"

    # A file at the output path is the caller's: the question is asked again and the file kept.
    existing = root / "existing.h"
    existing.write_bytes(b"kept")
    assert compile_to(source, existing)[0] == 1 and compiles() == 2, "a rejection was replayed over a file"
    assert existing.read_bytes() == b"kept"

    # A rejection that leaves a file at its output path is never stored.
    leaving = root / "leaving.elisa"
    leaving.write_text("def leaving() -> i64:\n    return 0\n")
    for number in (1, 2):
        compile_to(leaving, root / f"leaving{number}.h", FAKE_LEAVE_OUTPUT="1")
    assert compiles() == 4, "a rejection that wrote its output file was replayed"

print("s0cache replays a rejection only while its output path stays empty")
