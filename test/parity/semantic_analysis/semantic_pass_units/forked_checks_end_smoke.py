#!/usr/bin/env python3
"""The forks that check parts of a program end when the process they work for is gone.

A time limit usually ends only the process that was started. Forks that went on alone kept
their memory, and a check without end took more of it for as long as the machine had any.
"""

import os
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
STARTED_WITHIN = 60.0
# A fork looks every two seconds. The parts that are left take far longer, one after the other.
GONE_WITHIN = 9.0


def members(group: int) -> list[int]:
    listing = subprocess.run(["ps", "-Ao", "pid,pgid,stat"], capture_output=True, text=True, check=True).stdout
    rows = [line.split() for line in listing.splitlines()[1:]]
    return [int(row[0]) for row in rows if len(row) == 3 and row[1] == str(group) and not row[2].startswith("Z")]


def main() -> int:
    compiler = os.environ.get("ELISAC") or str(ROOT / "bin/elisac-stage1")
    environment = {**os.environ, "ELISACORE_STD_INTERNALS": "1", "ELISA_STAGE1_CHECK_PARTS": "1"}
    front = subprocess.Popen([compiler, "-emit", "check", str(ROOT / "src/driver/elisac.elisa")], env=environment,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    begun = time.monotonic()
    while len(members(front.pid)) < 4 and front.poll() is None and time.monotonic() - begun < STARTED_WITHIN:
        time.sleep(0.05)
    forks = len(members(front.pid)) - 1
    os.kill(front.pid, signal.SIGKILL)
    front.wait()
    ended = time.monotonic()
    while members(front.pid) and time.monotonic() - ended < GONE_WITHIN:
        time.sleep(0.1)
    left = members(front.pid)
    for process in left:
        os.kill(process, signal.SIGKILL)
    if forks < 3:
        print(f"forked checks end smoke FAIL: only {forks} forks were seen")
        return 1
    if left:
        print(f"forked checks end smoke FAIL: {len(left)} of {forks} forks went on for {GONE_WITHIN:.0f} seconds")
        return 1
    print("forked checks end smoke: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
