#!/usr/bin/env python3
"""An operator on a value of an enum calls the method that the program declares for it. Without one
the program is refused, with a message that says how to give the enum the operator. A range of
members needs none: it compares their places in the enum.

Each program that runs returns 7. Each kind of enum goes through the same programs: one of bare
variants, a const enum, one whose variants have fields, and one that inherits from another.
"""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
ANSWER = 7

KINDS = {
    "bare variants": "enum Tone:\n    Low\n    High\n    Loud\n",
    "const enum": "const enum Tone of u8:\n    Low = 3\n    High = 9\n    Loud = 200\n",
    "variants with fields": "enum Tone:\n    Low\n    High\n    Loud(by: i64)\n",
    "child of an enum": "enum Sound:\n    Silent\n\nenum Tone is Sound:\n    Low\n    High\n    Loud\n",
}
IS_HIGH = """
def is_high(tone: Tone) -> bool:
    match tone:
        Tone.High: true
        _: false
"""
BINARY = {
    "+": ("Add", "__add__"), "-": ("Sub", "__sub__"), "*": ("Mul", "__mul__"), "/": ("Div", "__div__"),
    "%": ("Rem", "__rem__"), "&": ("BitAnd", "__and__"), "|": ("BitOr", "__or__"), "^": ("BitXor", "__xor__"),
}
SHIFTS = {"<<": ("Shl", "__lshift__"), ">>": ("Shr", "__rshift__")}
UNARY = {"-": ("Neg", "__neg__"), "~": ("BitNot", "__invert__")}


def implements(protocol, method, parameters="self: Tone, other: Tone", result="Tone", body="Tone.High"):
    return f"\nimpl {protocol} for Tone:\n    def {method}({parameters}) -> {result}:\n        {body}\n"


def main_with(*lines):
    return "\ndef main() -> i32:\n" + "".join(f"    {line}\n" for line in lines)


def high_if(value):
    return f"return {ANSWER} if is_high({value}) else 1"


LOW = "low: Tone = Tone.Low"
ADD = implements("Add", "__add__")
COUNTED = "self: Tone, count: u64"


def running_programs(declaration):
    """What runs, by name: the program after the declaration of the enum."""
    programs = {}
    for operator, (protocol, method) in BINARY.items():
        programs[f"left {operator} right"] = implements(protocol, method) + main_with(LOW, high_if(f"low {operator} low"))
    for operator, (protocol, method) in SHIFTS.items():
        shift = implements(protocol, method, COUNTED, body="Tone.High if count == 2 else self")
        programs[f"value {operator} count"] = shift + main_with(LOW, high_if(f"low {operator} 2"))
    for operator, (protocol, method) in UNARY.items():
        programs[f"{operator}value"] = implements(protocol, method, "self: Tone") + main_with(LOW, high_if(f"{operator}low"))
    less = "return -1 if is_high(self) and not is_high(other) else (0 if is_high(self) == is_high(other) else 1)"
    days = "\ndef __sub__(self: Tone, other: Tone) -> i64: 7\n"
    programs |= {
        "variants": ADD + main_with(high_if("Tone.Low + Tone.Low")),
        "a local without a type": ADD + main_with("sum = Tone.Low + Tone.Low", high_if("sum")),
        "a chain": ADD + main_with(LOW, high_if("low + low + low")),
        "references": ADD + "\ndef joined(left: Tone&, right: Tone&) -> Tone: left + right\n" + main_with(LOW, high_if("joined(&low, &low)")),
        "a value and a reference": ADD + "\ndef joined(left: Tone, right: Tone&) -> Tone: left + right\n" + main_with(LOW, high_if("joined(low, &low)")),
        "a sign before a reference": implements("Neg", "__neg__", "self: Tone") + "\ndef turned(tone: Tone&) -> Tone: -tone\n" + main_with(LOW, high_if("turned(&low)")),
        "+= of a reference": ADD + "\ndef joined(start: Tone, more: Tone&) -> Tone:\n    tone: mutable Tone = start\n    tone += more\n    tone\n" + main_with(LOW, high_if("joined(low, &low)")),
        "a field": ADD + "\nstruct Note:\n    tone: Tone\n" + main_with("note: Note = Note{tone: Tone.Low}", high_if("note.tone + note.tone")),
        "an operand of another type": "\ndef __add__(self: Tone, other: i64) -> Tone: Tone.High if other == 5 else self\n" + main_with(LOW, high_if("low + 5")),
        "a number on the left": "\ndef __add__(self: i64, other: Tone) -> Tone: Tone.High if self == 5 else other\n" + main_with(LOW, "five: i64 = 5", high_if("five + low")),
        "a result of another type": days + main_with(LOW, "return (low - low).i32()"),
        "a local with a result of another type": days + main_with(LOW, "gap = low - low", "return gap.i32()"),
        "+= by __add__": ADD + main_with("tone: mutable Tone = Tone.Low", "tone += Tone.Low", high_if("tone")),
        "|= by __or__": implements("BitOr", "__or__") + main_with("tone: mutable Tone = Tone.Low", "tone |= Tone.Low", high_if("tone")),
        "+= in place": implements("AddAssign", "__iadd__", "self: mutable Tone&, other: Tone&", "void", "self <- Tone.High") + main_with("tone: mutable Tone = Tone.Low", "tone += Tone.Low", high_if("tone")),
        "+= of the value itself": implements("AddAssign", "__iadd__", "self: mutable Tone&, other: Tone&", "void", "self <- Tone.Low if other == Tone.High else Tone.High") + main_with("tone: mutable Tone = Tone.Low", "tone += tone", high_if("tone")),
        "a type parameter": ADD + "\ndef twice[T: Add](value: T) -> T: value + value\n" + main_with(high_if("twice[Tone](Tone.Low)")),
        "an own order": implements("Ord", "__cmp__", result="i64", body=less) + main_with(f"return {ANSWER} if Tone.High < Tone.Low and Tone.Low > Tone.High and Tone.High <= Tone.High and not (Tone.Low < Tone.High) else 1"),
        "an own ==": implements("Eq", "__eq__", result="bool", body="true") + main_with(LOW, "high: Tone = Tone.High", f"return {ANSWER} if low == high and not (low != high) else 1"),
        "the built-in ==": main_with(LOW, "high: Tone = Tone.High", f"return {ANSWER} if low != high and low == low else 1"),
        "the built-in == beside another operator": ADD + main_with(LOW, "high: Tone = Tone.High", f"return {ANSWER} if low != high and low == low else 1"),
    }
    return {name: declaration + IS_HIGH + text for name, text in programs.items()}


def range_programs(declaration):
    """What asks whether a member lies in a range: by the places in the enum, not by its operators."""

    def of_middle(test, before=""):
        asked = "mask: i64 = " + " + ".join(f"({place} if found(Tone.{name}) else 0)" for place, name in ((1, "Low"), (2, "High"), (4, "Loud")))
        return f"{before}\ndef found(tone: Tone) -> bool:\n    {test}\n" + main_with(asked, f"return {ANSWER} if mask == 2 else 1")

    limits = "\ndef held(tone: Tone) -> Tone:\n    {}\n    tone\n"
    programs = {
        "a closed range": of_middle("tone in {Tone.High..=Tone.High}"),
        "an open range": of_middle("tone in {Tone.High..<Tone.Loud}"),
        "a range outside braces": of_middle("tone in Tone.High..<Tone.Loud"),
        "a range in a list": of_middle("tone in [Tone.High..<Tone.Loud]"),
        "bounds without the enum": of_middle("tone in {.High..=High}"),
        "a range beside a member": of_middle("tone not in {.Low..<High, .Loud}"),
        "bounds in locals": of_middle("low: Tone = Tone.High\n    high: Tone = Tone.Loud\n    tone in {low..<high}"),
        "a bound in a constant": of_middle("tone in {Tone.High..<TOP}", "\nconst TOP: Tone = Tone.Loud\n"),
        "a range in an arm": of_middle("match tone:\n        _ if tone in {Tone.High..<Tone.Loud}: true\n        _: false"),
        "a range over a type parameter": of_middle("within[Tone](tone, Tone.High, Tone.Loud)", "\ndef within[T](value: T, low: T, high: T) -> bool: value in {low..<high}\n"),
        "a range before a call": limits.format("requires tone in {Tone.Low..=Tone.High}") + main_with(high_if("held(Tone.High)")),
        "a range after a call": limits.format("ensures result in {Tone.Low..<Tone.Loud}") + main_with(high_if("held(Tone.High)")),
        "a value that is computed once": "\ndef taken(count: mutable i64&) -> Tone:\n    count <- count + 1\n    Tone.Loud\n"
        + main_with("count: mutable i64 = 0", "found: bool = taken(&count) in {Tone.Low..<Tone.High, Tone.High..=Tone.Loud}", f"return {ANSWER} if found and count == 1 else 1"),
    }
    return {name: declaration + IS_HIGH + text for name, text in programs.items()}


def refused_programs(declaration, kind):
    """What is refused, by name: the program and a part of the message."""
    by_number = "; write `.i64()` for its number, or give it one with " if kind == "const enum" else "; give it one with "

    def without(operator, protocol):
        return f"Tone has no {operator}{by_number}`impl {protocol} for Tone`"

    def uses(parameters, statement):
        return f"\ndef uses({parameters}) -> void:\n    {statement}\n" + main_with("return 0")

    both, plus = "left: Tone, right: Tone", without("+", "Add")
    programs = {f"left {operator} right": (uses(both, f"_ = left {operator} right"), without(operator, protocol)) for operator, (protocol, _) in BINARY.items()}
    programs |= {f"value {operator} count": (uses("tone: Tone", f"_ = tone {operator} 2"), without(operator, protocol)) for operator, (protocol, _) in SHIFTS.items()}
    programs |= {f"{operator}value": (uses("tone: Tone", f"_ = {operator}tone"), without(operator, protocol)) for operator, (protocol, _) in UNARY.items()}
    programs |= {f"left {operator} right": (uses(both, f"_ = left {operator} right"), without(operator, "Ord")) for operator in ("<", "<=", ">", ">=")}
    programs |= {
        "references": (uses("left: Tone&, right: Tone&", "_ = left + right"), plus),
        "a number on the right": (uses("tone: Tone, count: i64", "_ = tone + count"), f"Tone has no +{by_number}`def __add__(self: Tone, other: i64)`"),
        "a number on the left": (uses("tone: Tone, count: i64", "_ = count + tone"), f"Tone has no +{by_number}`def __add__(self: i64, other: Tone)`"),
        "a field": ("\nstruct Note:\n    tone: Tone\n" + uses("note: Note&", "_ = note.tone + note.tone"), plus),
        "an element": (uses("tones: view[Tone]", "_ = tones[0] + tones[1]"), plus),
        "a result": ("\ndef low() -> Tone: Tone.Low\n" + uses("", "_ = low() + low()"), plus),
        "variants": (uses("", "_ = Tone.Low + Tone.High"), plus),
        "a comprehension": (uses("tones: view[Tone]", "_ = [tone + tone for tone in tones]"), plus),
        "+=": (uses("start: Tone", "tone: mutable Tone = start\n    tone += start"), plus),
        "|=": (uses("start: Tone", "tone: mutable Tone = start\n    tone |= start"), without("|", "BitOr")),
        "+= on a number": (uses("tone: Tone", "count: mutable i64 = 0\n    count += tone"), f"Tone has no +{by_number}`def __add__(self: i64, other: Tone)`"),
        "a type parameter": ("\ndef twice[T: Add](value: T) -> T: value + value\n" + main_with("_ = twice[Tone](Tone.Low)", "return 0"), "Add"),
        "another operator only": (ADD + uses(both, "_ = left - right"), without("-", "Sub")),
        "the operator of a struct only": ("\nstruct Money:\n    cents: i64\n\nimpl Add for Money:\n    def __add__(self: Money, other: Money) -> Money: self\n" + uses(both, "_ = left + right"), plus),
        "the operator of another enum only": ("\nenum Color:\n    Red\n    Blue\n\nimpl Add for Color:\n    def __add__(self: Color, other: Color) -> Color: self\n" + uses(both, "_ = left + right"), plus),
        "a truth value": (uses(both, "_ = left and right"), "logical operator requires bool operands"),
        "not": (uses("tone: Tone", "_ = not tone"), "not operator requires bool operand"),
    }
    return {name: (declaration + IS_HIGH + text, message) for name, (text, message) in programs.items()}


def constant_programs():
    """The same in constants and globals, which are computed while compiling."""
    declaration = KINDS["const enum"]
    needs = "Tone has no {}; write `.i64()` for its number"
    same = "\nconst SAME: bool = Tone.Low == Tone.High\n" + main_with(f"return 1 if SAME else {ANSWER}")
    runs = {"the built-in == in a constant": declaration + same, "numbers of members": declaration + "\nconst SUM: u8 = Tone.Low.u8() + Tone.High.u8()\n" + main_with("return (SUM - 5).i32()")}
    refused = {
        "a constant": ("const SUM: u8 = Tone.Low + Tone.High", needs.format("+")),
        "a constant of the enum": ("const JOINED: Tone = Tone.Low | Tone.High", needs.format("|")),
        "a global": ("global mutable sum: u8 = Tone.Low + Tone.High", needs.format("+")),
        "an operator of its own in a constant": (JOINS + "\nconst JOINED: Tone = Tone.Low | Tone.High", "cannot call the | of Tone (`__or__`); write its value out, or calculate with `.i64()`"),
        "an operator of its own in a global": (JOINS + "\nglobal mutable joined: Tone = Tone.Low | Tone.High", "cannot call the | of Tone (`__or__`)"),
        "an own == in a constant": (implements("Eq", "__eq__", result="bool", body="true") + "\nconst SAME: bool = Tone.Low == Tone.High", "cannot call the == of Tone (`__eq__`)"),
        "an operator of a struct in a constant": (MONEY + "\nconst ONE: Money = Money{cents: 1}\nconst TWO: Money = ONE + ONE", "cannot call the + of Money (`__add__`); write its value out"),
        "a member of another enum": ("const enum Next of u8:\n    First = Tone.Low + 1", needs.format("+")),
        "a comparison with a number": ("def is_low(tone: Tone) -> bool: tone == 3", "cannot compare Tone and int"),
    }
    return runs, {name: (f"{declaration}\n{text}\n{main_with('return 0')}", message) for name, (text, message) in refused.items()}


JOINS = implements("BitOr", "__or__")
MONEY = """
struct Money:
    cents: i64

impl Add for Money:
    def __add__(self: Money, other: Money) -> Money: Money{cents: self.cents + other.cents}
"""
# Enums that have no `==` of their own accord: one with an array in a variant, and a recursive one.
EQUAL_BY_COUNT = """
enum Row:
    Empty
    Full(items: darray[i64])

impl Eq for Row:
    def __eq__(self: Row, other: Row) -> bool: length_of(self) == length_of(other)

def length_of(row: Row) -> usize:
    match row:
        Row.Full(items): items.count
        Row.Empty: 0

def main() -> i32:
    left: Row = Row.Full([1, 2])
    right: Row = Row.Full([3, 4])
    return 7 if left == right and left != Row.Empty else 1
"""
EQUAL_BY_DEPTH = """
enum Tree:
    Leaf
    Node(inner: Tree)

impl Eq for Tree:
    def __eq__(self: Tree, other: Tree) -> bool: depth_of(self) == depth_of(other)

def depth_of(tree: Tree) -> i64:
    match tree:
        Tree.Node(inner): 1 + depth_of(inner)
        Tree.Leaf: 0

def main() -> i32:
    left: Tree = Tree.Node(Tree.Leaf)
    right: Tree = Tree.Node(Tree.Leaf)
    return 7 if left == right and left != Tree.Leaf else 1
"""
MODULE = """
module Sounds:
    public:
        const enum Tone of u8:
            Low = 1
            High = 2

        impl Add for Tone:
            def __add__(self: Tone, other: Tone) -> Tone: Tone.High

def main() -> i32:
    sum: Sounds::Tone = Sounds::Tone.Low + Sounds::Tone.Low
    return 7 if sum == Sounds::Tone.High else 1
"""


class Checker:
    def __init__(self, folder):
        self.compiler = os.environ.get("ELISA_STAGE1_BIN", str(ROOT / "bin/elisac-stage1"))
        self.runtime = os.environ.get("ELISA_RUNTIME_OBJ", str(ROOT / "build/runtime/elisacore_runtime.o"))
        self.source, self.object, self.program = (Path(folder) / name for name in ("main.elisa", "main.o", "main"))
        self.failures = []

    def compile(self, text, level):
        self.source.write_text('include "std:operators.elisa"\n\n' + text)
        command = [self.compiler, level, "-emit", "obj", "-o", str(self.object), str(self.source)]
        result = subprocess.run(command, capture_output=True, text=True, timeout=300, env={**os.environ, "ELISA_DIAGNOSTIC_STYLE": "plain"})
        lines = [line for line in (result.stdout + result.stderr).splitlines() if line and "warning:" not in line]
        return result.returncode, " / ".join(lines).replace(str(self.source), "main.elisa")

    def expect_answer(self, name, text):
        for level in ("-O0", "-O2"):
            status, said = self.compile(text, level)
            if status != 0:
                self.failures.append(f"{name} at {level} is not compiled: {said[:300]}")
                return
            subprocess.run(["cc", str(self.object), self.runtime, "-o", str(self.program), "-lm", "-lpthread"], check=True, capture_output=True, timeout=300)
            answer = subprocess.run([str(self.program)], timeout=60).returncode
            if answer != ANSWER:
                self.failures.append(f"{name} at {level} gives {answer}")

    def expect_refusal(self, name, text, message):
        status, said = self.compile(text, "-O0")
        if status == 0:
            self.failures.append(f"{name} is accepted")
        elif message not in said:
            self.failures.append(f"{name} is refused with other words: {said[:300]}")


def main():
    runs, refused = constant_programs()
    runs |= {"an enum of a module": MODULE, "an enum with an array": EQUAL_BY_COUNT, "a recursive enum": EQUAL_BY_DEPTH}
    for kind, declaration in KINDS.items():
        runs |= {f"{kind}: {name}": text for name, text in running_programs(declaration).items()}
        if kind in ("bare variants", "const enum"):
            runs |= {f"{kind}: {name}": text for name, text in range_programs(declaration).items()}
        refused |= {f"{kind}: {name}": case for name, case in refused_programs(declaration, kind).items()}
    with tempfile.TemporaryDirectory(prefix="enum-operators-") as folder:
        checker = Checker(folder)
        for name, text in runs.items():
            checker.expect_answer(name, text)
        for name, (text, message) in refused.items():
            checker.expect_refusal(name, text, message)
    for failure in checker.failures:
        print(f"enum operators smoke FAIL: {failure}", file=sys.stderr)
    if checker.failures:
        return 1
    print(f"enum operators smoke OK: {len(runs)} programs run, {len(refused)} are refused")
    return 0


if __name__ == "__main__":
    sys.exit(main())
