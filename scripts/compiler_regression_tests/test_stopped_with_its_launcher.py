#!/usr/bin/env python3
"""A request to stop scripts/elisac_stage1.sh stops the compiler that it started."""
import os
from pathlib import Path
import signal
import subprocess
import time

root = Path(__file__).resolve().parents[2]
SECONDS = "61.25"


def compilers(launcher: int) -> list[int]:
    """The processes that LAUNCHER started to compile, by their numbers."""
    listed = subprocess.run(["ps", "-axo", "pid=,ppid=,args="], capture_output=True, text=True, check=True).stdout
    rows = [line.split(None, 2) for line in listed.splitlines()]
    return [int(row[0]) for row in rows if int(row[1]) == launcher and row[2:] == [f"/bin/sleep {SECONDS}"]]


def runs(number: int) -> bool:
    try:
        os.kill(number, 0)
    except ProcessLookupError:
        return False
    return True


for request in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
    # A program that takes long stands for the compiler.
    environment = os.environ | {"ELISA_STAGE1_BIN": "/bin/sleep", "ELISA_ALLOW_STALE_STAGE1": "1"}
    launcher = subprocess.Popen(["bash", str(root / "scripts/elisac_stage1.sh"), SECONDS], env=environment,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    end = time.monotonic() + 20
    started: list[int] = []
    while not started and launcher.poll() is None and time.monotonic() < end:
        started = compilers(launcher.pid)
        time.sleep(0.02)
    launcher.send_signal(request)
    launcher.wait(timeout=20)
    left = [number for number in started if runs(number)]
    for number in left:
        os.kill(number, signal.SIGKILL)
    told = launcher.communicate(timeout=20)[0]
    if not started or left or launcher.returncode != 128 + request:
        raise SystemExit(f"{request.name}: started {started}, still running {left}, status {launcher.returncode}\n{told}")
print("PASS the compiler stops with the script that started it")
