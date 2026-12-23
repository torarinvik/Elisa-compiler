#!/usr/bin/env bash
# Every argument arrives as the value that was passed, however many there are: Elisa's
# arguments in a Python callable, and Python's texts in an exported function. A view and a text
# are a pointer and a length to Elisa. The two part company where the argument registers run
# out, after a different number of arguments on each machine (six registers on x86-64, eight
# on ARM64), so each signature here is tried with more arguments than any machine has
# registers for.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

python3 -I - "$WORK" <<'PY'
"""Write a module whose functions each call a callable of another signature, and its test."""
import itertools
import pathlib
import sys

PARTS = {
    "views": ("view[i64]",),
    "numbers_and_views": ("i64", "view[f64]"),
    "views_and_floats": ("view[i32]", "f64"),
    "mixed": ("f64", "view[u8]", "i64", "bool", "view[f32]"),
    "writable": ("mutable view[i64]", "view[i64]", "f64"),
}
MOST_ARGUMENTS = 14
MOST_BEFORE = 9


def argument(kind: str, position: int) -> tuple[str, str]:
    """The Elisa expression passed at `position`, and what Python should receive."""
    if kind == "i64":
        return f"{100 + position}", repr(100 + position)
    if kind == "f64":
        return f"{position}.5", repr(position + 0.5)
    if kind == "bool":
        return ("true", "True") if position % 2 else ("false", "False")
    element = kind[kind.index("[") + 1 : -1]
    length = position % 4 + 1
    values = [position + index for index in range(length)]
    return f"kept_{element}_{position}[:]", repr([float(value) for value in values] if element[0] == "f" else values)


functions: list[str] = []
exports: list[str] = []
expected: list[str] = []
for name, cycle in PARTS.items():
    for count in range(1, MOST_ARGUMENTS + 1):
        kinds = list(itertools.islice(itertools.cycle(cycle), count))
        passed = [argument(kind, position) for position, kind in enumerate(kinds)]
        lines = [f"def {name}_{count}(receive: fn({', '.join(kinds)}) -> bool) -> bool:"]
        for position, kind in enumerate(kinds):
            if "[" in kind:
                element = kind[kind.index("[") + 1 : -1]
                fraction = ".0" if element[0] == "f" else ""
                values = ", ".join(f"{position + index}{fraction}" for index in range(position % 4 + 1))
                mutable = "mutable " if kind.startswith("mutable ") else ""
                lines.append(f"    kept_{element}_{position}: {mutable}darray[{element}] = [{values}]")
        lines.append(f"    receive({', '.join(expression for expression, _ in passed)})")
        functions.append("\n".join(lines))
        exports.append(f"    fn {name}_{count} = {name}_{count}")
        expected.append(f'    "{name}_{count}": [{", ".join(value for _, value in passed)}],')

# Exported functions that take one to four texts after so many numbers. One that can fail also
# has a pointer in front, to where its result goes.
functions.insert(0, "error Trouble:\n    Wrong")
texts: list[str] = []
NUMBERS = {"integers": ("i64",), "floats": ("f64",), "both": ("i64", "f64")}
for (kind, cycle), fails, before, count in itertools.product(NUMBERS.items(), (False, True), range(MOST_BEFORE + 1), range(1, 5)):
    name = f"{'failing' if fails else 'plain'}_{count}_after_{before}_{kind}"
    kinds = list(itertools.islice(itertools.cycle(cycle), before))
    parameters = [f"n{index}: {number}" for index, number in enumerate(kinds)] + [f"text{index}: sview" for index in range(count)] + ["last: i64"]
    parts = [f"n{index}.i64()" for index in range(before)] + [f"{10 ** (index + 2)} * text{index}.len.i64()" for index in range(count)] + ["1000000 * last"]
    failure = "    raise Trouble.Wrong if last < 0\n" if fails else ""
    functions.append(f"def {name}({', '.join(parameters)}) -> i64{' error[Trouble]' if fails else ''}:\n{failure}    {' + '.join(parts)}")
    exports.append(f"    fn {name} = {name}")
    passed = [repr(index + (1 if number == "i64" else 1.0)) for index, number in enumerate(kinds)] + [repr("x" * (index + 3)) for index in range(count)] + ["5"]
    right = before * (before + 1) // 2 + sum(10 ** (index + 2) * (index + 3) for index in range(count)) + 5000000
    texts.append(f"    ({name!r}, arguments.{name}({', '.join(passed)}), {right}),")

work = pathlib.Path(sys.argv[1])
(work / "arguments.elisa").write_text("\n\n".join(functions) + "\n\nexport pymodule arguments:\n" + "\n".join(exports) + "\n")
(work / "check.py").write_text(
    "import arguments\n\nEXPECTED = {\n" + "\n".join(expected) + "\n}\n"
    "wrong = []\n"
    "for name, values in EXPECTED.items():\n"
    "    received = []\n"
    "    def receive(*parts):\n"
    "        received.extend(part.tolist() if isinstance(part, memoryview) else part for part in parts)\n"
    "        return True\n"
    "    answer = getattr(arguments, name)(receive)\n"
    "    if answer is not True or received != values:\n"
    "        wrong.append(f'{name}: received {received}, not {values}')\n"
    "for name, answer, right in (\n" + "\n".join(texts) + "\n):\n"
    "    if answer != right:\n"
    "        wrong.append(f'{name}: {answer}, not {right}')\n"
    "print('\\n'.join(wrong))\n"
    "raise SystemExit(1 if wrong or len(EXPECTED) != 70 else 0)\n"
)
PY

for level in -O0 -O2; do
    mkdir -p "$WORK/$level"
    bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit pymodule-so -o "$WORK/$level/arguments.so" \
        "$WORK/arguments.elisa" >"$WORK/build.log" 2>&1 || {
        cat "$WORK/build.log" >&2
        echo "pymodule callable arguments smoke FAIL: the module did not build at $level" >&2
        exit 1
    }
    PYTHONPATH="$WORK/$level" python3 "$WORK/check.py" >"$WORK/check.log" 2>&1 || {
        cat "$WORK/check.log" >&2
        echo "pymodule callable arguments smoke FAIL: other values arrived at $level" >&2
        exit 1
    }
done
echo "pymodule callable arguments smoke OK"
