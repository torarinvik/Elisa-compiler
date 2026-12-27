#!/usr/bin/env python3
"""The check of what leaves a region takes no longer than the program is long.

It keeps the region of every name. After an `if` it once added all names again instead of
updating them, so 37 of them in a row took more memory than any machine has.
"""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

BRANCHES = 60
SECONDS = 30


def program(branches: int) -> str:
    lines = [
        "module Chain:",
        "    public:",
        "        def noted(out: mutable darray[u8]&, value: i64) -> bool can[Memory.Allocate, Abort.Panic]:",
        "            out.push(value.u8())",
        "            value > 0",
        "",
        "        def chain(out: mutable darray[u8]&, values: darray[i64]&) -> bool can[Memory.Allocate, Abort.Panic]:",
        "            while place < values.count |place: usize = 0, values|:",
        "                doubled: bool =",
        "                    for prior in 0..<place |found: bool = false| -> found:",
        "                        found <- true if values[prior] == values[place]",
        "                return false if doubled",
        "                place <- place + 1",
        "            done: bool = |out|",
        "                step0: bool = noted(out, 1)",
    ]
    for number in range(1, branches):
        lines += [
            f"                out.push(44) if step{number - 1}",
            f"                step{number}: bool = step{number - 1} and noted(out, {number})",
        ]
    lines += [f"                step{branches - 1}", "            return false if not done", "            done", ""]
    return "\n".join(lines)


def main() -> int:
    compiler = os.environ.get("ELISAC") or str(Path(__file__).resolve().parents[4] / "bin/elisac-stage1")
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "chain.elisa")
        with open(path, "w", encoding="utf-8") as file:
            file.write(program(BRANCHES))
        try:
            result = subprocess.run([compiler, "-emit", "check", path], capture_output=True, text=True, timeout=SECONDS, check=False)
        except subprocess.TimeoutExpired:
            print(f"branch chain smoke FAIL: the check of {BRANCHES} branches does not end")
            return 1
    if result.returncode != 0:
        print("branch chain smoke FAIL:", result.stderr[-2000:])
        return 1
    print("branch chain smoke: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
