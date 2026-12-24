"""Applies each rewrite that -Wnever-leak suggests for a program, one at a time.

    never_leak_suggestions.py COMPILER WORK_DIRECTORY PROGRAM...

Every rewritten program has to compile and to end with 0, like the program itself.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

# The suggested lines are printed this much further in than they stand in the file.
MARGIN = " " * 6


def findings(report: str) -> list[list[str]]:
    """The lines of each finding in REPORT."""
    found: list[list[str]] = []
    for line in report.splitlines():
        if "[-Wnever-leak]" in line:
            found.append([])
        if found:
            found[-1].append(line)
    return found


def line_numbers(text: str) -> list[int]:
    """The lines that TEXT names, both ends of `lines 4-7`."""
    return [int(number) for span in re.findall(r"\blines? (\d+(?:-\d+)?)", text) for number in span.split("-")]


def suggestion(finding: list[str]) -> tuple[str, list[str]] | None:
    """What a finding says before its rewrite, and the rewrite; None where it only gives advice."""
    for index, line in enumerate(finding):
        if line.startswith("  fix") and line.endswith(":"):
            rewrite: list[str] = []
            for suggested in finding[index + 1 :]:
                if suggested and not suggested.startswith(MARGIN):
                    break
                rewrite.append(suggested[len(MARGIN) :])
            return line, rewrite
    return None


def rewritten(program: list[str], finding: list[str]) -> list[str] | None:
    """PROGRAM with the rewrite of FINDING in the place of the lines it stands for."""
    suggested = suggestion(finding)
    if suggested is None:
        return None
    advice, rewrite = suggested
    declared = line_numbers(finding[1])[0]
    if "delete the declaration" in advice:
        deleted, first, last = line_numbers(advice)[:3]
        return program[: deleted - 1] + program[deleted : first - 1] + rewrite + program[last:]
    if advice.startswith("  fix: replace "):
        first, last = line_numbers(advice)
        return program[: first - 1] + rewrite + program[last:]
    if "thread the value" in advice:
        changed = line_numbers(finding[1])[1]
        return program[: changed - 1] + rewrite + program[changed:]
    # Any other rewrite ends with the statement that follows the last use.
    used = max(line_numbers(finding[1])[:2])
    following = program.index(rewrite[-1], used)
    return program[: declared - 1] + rewrite + program[following + 1 :]


def outcome(compiler: str, attempt: Path) -> str:
    """Why the program ATTEMPT is wrong, or "" when it compiles and ends with 0."""
    executable = attempt.with_suffix("")
    built = subprocess.run([compiler, "-O0", "-emit", "exe", "-o", str(executable), str(attempt)], capture_output=True, text=True)
    if built.returncode != 0:
        refusals = [line for line in built.stderr.splitlines() if "warning:" not in line][:3]
        return "the rewritten program is refused: " + " / ".join(refusals)
    status = subprocess.run([str(executable)]).returncode
    return f"the rewritten program ends with {status}" if status != 0 else ""


def check(compiler: str, work: Path, source: Path) -> tuple[int, int]:
    """How many rewrites were applied to the program SOURCE, and how many of them are wrong."""
    program = source.read_text(encoding="utf-8").splitlines()
    checked = subprocess.run([compiler, "-Wnever-leak=strict", "-emit", "check", str(source)], capture_output=True, text=True, check=True)
    applied = 0
    wrong = 0
    for number, finding in enumerate(findings(checked.stdout + checked.stderr)):
        changed = rewritten(program, finding)
        if changed is None:
            continue
        applied += 1
        attempt = work / f"{source.stem}_{number}.elisa"
        attempt.write_text("\n".join(changed) + "\n", encoding="utf-8")
        fault = outcome(compiler, attempt)
        if fault:
            wrong += 1
            print("\n".join([*finding, fault, ""]))
    return applied, wrong


def main() -> int:
    compiler, work = sys.argv[1], Path(sys.argv[2])
    results = [check(compiler, work, Path(source)) for source in sys.argv[3:]]
    applied = sum(result[0] for result in results)
    wrong = sum(result[1] for result in results)
    print(f"{applied} suggestions applied, {wrong} wrong")
    return 1 if wrong or any(result[0] == 0 for result in results) or not results else 0


if __name__ == "__main__":
    sys.exit(main())
