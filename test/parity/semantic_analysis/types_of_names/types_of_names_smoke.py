#!/usr/bin/env python3
"""The check knows the type of a name wherever the name comes from.

Every way to get a name (loops, comprehensions, patterns, `is`, `catch`, lambdas, ...) is combined
with every kind of value and every kind of use. The value is always of another type than the use
asks for: an enum with payloads is wanted, or a number where the value is such an enum. So each
combination must be refused at its own line, with both types named. Where the check does not know
the type, the combination is counted in UNKNOWN, and the test fails when that count changes in
either direction: no new place slips in unseen. Default values of a wrong type are refused as well.

Usage: types_of_names_smoke.py [COMPILER] [--list]
"""
from collections import Counter
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[4]

# The kinds of value, each with a value of its type.
KINDS = {
    "usize": "1",
    "bool": "true",
    "f64": "0.5",
    "sview": '"text"',
    "Point": "Point{across: 1, down: 2}",
    "Other": "Other.Left(5)",
    "Mode": "Mode.Fast",
    "Shape": "Shape.Dot(5)",
}
HASHED = ("usize", "sview")

COMMON = """\
include "std:runtime.elisa"

enum Shape:
    Dot(place: i64)
    Nothing

enum Other:
    Left(value: i64)
    Right

const enum Mode of u8:
    Slow
    Fast

struct Point:
    across: i64
    down: i64

struct Holder:
    shape: Shape
    count: usize

def takes(shape: Shape) -> i64:
    match shape:
        Shape.Dot(place): place
        Shape.Nothing: 0

def held(holder: Holder) -> i64: takes(holder.shape)

def number_of(count: usize) -> i64: count.i64()

"""

# What a source needs beside its function, for the type T with the name N.
HELPERS = """\
enum Box_N:
    Full(value: T)
    Empty

enum Case_N:
    Both(box: Box_N, value: T)
    Neither

struct Bag_N:
    items: darray[T]
    value: T

error Fault_N:
    Broken(value: T)

struct Row_N:
    kept: darray[T]

impl Seq[T] for Row_N:
    def __len__(self: Row_N&) -> usize: self.kept.len

    def __at__(self: Row_N&, position: usize) -> T: self.kept[position]

struct Walk_N:
    kept: darray[T]

impl Iterable[T] for Walk_N:
    type Cursor = usize

    def __start__(self: Walk_N&) -> usize: 0

    def __more__(self: Walk_N&, cursor: usize) -> bool: cursor < self.kept.len

    def __item__(self: Walk_N&, cursor: usize) -> T: self.kept[cursor]

    def __advance__(self: Walk_N&, cursor: usize) -> usize: cursor + 1

def made_N() -> darray[T]: [EXAMPLE]

def one_N() -> T: EXAMPLE

def maybe_N(count: usize) -> T?:
    return null if count == 0
    EXAMPLE

def pair_N() -> (first: T, second: T): (EXAMPLE, EXAMPLE)

def risky_N(count: usize) -> T error[Fault_N]:
    raise Fault_N.Broken(EXAMPLE) if count == 0
    EXAMPLE

"""

# Where a name comes from: the parameters, and the lines around the use of `value`.
STATEMENTS = {
    "loop over a darray": ("items: darray[T]", ["for value in items:", "    USE"]),
    "loop over an array": ("items: T[3]", ["for value in items:", "    USE"]),
    "loop over a view": ("items: view[T]", ["for value in items:", "    USE"]),
    "loop over a reference": ("items: darray[T]&", ["for value in items:", "    USE"]),
    "loop over a slice": ("items: darray[T]", ["for value in items[0:1]:", "    USE"]),
    "loop over a call": ("count: usize", ["for value in made_N():", "    USE"]),
    "loop over a field": ("bag: Bag_N", ["for value in bag.items:", "    USE"]),
    "loop over rows": ("rows: darray[darray[T]]", ["for row in rows:", "    for value in row:", "        USE"]),
    "loop over optionals": ("items: darray[T?]", ["for item in items:", "    if item is value:", "        USE"]),
    "loop over a set": ("items: set[T]", ["for value in items:", "    USE"]),
    "key of a dict": ("table: dict[T, usize]", ["for value, count in table:", "    USE"]),
    "one name for a dict": ("table: dict[T, usize]", ["for value in table:", "    USE"]),
    "value of a dict": ("table: dict[usize, T]", ["for key, value in table:", "    USE"]),
    "enumerate, the item": ("items: darray[T]", ["for place, value in items.enumerate():", "    USE"]),
    "enumerate, the item of a view": ("items: view[T]", ["for place, value in items.enumerate():", "    USE"]),
    "zip, the first": ("items: darray[T], counts: darray[usize]", ["for value, count in items.zip(counts):", "    USE"]),
    "zip, the second": ("items: darray[T], counts: darray[usize]", ["for count, value in counts.zip(items):", "    USE"]),
    "zip, the third": ("items: darray[T], counts: darray[usize]", ["for count, more, value in counts.zip(counts, items):", "    USE"]),
    "zip and enumerate": ("items: darray[T], counts: darray[usize]", ["for place, count, value in counts.zip(items).enumerate():", "    USE"]),
    "rev": ("items: darray[T]", ["for value in rev(items):", "    USE"]),
    "rev and enumerate": ("items: darray[T]", ["for place, value in rev(items.enumerate()):", "    USE"]),
    "loop over pairs": ("pairs: darray[(count: usize, item: T)]", ["for count, value in pairs:", "    USE"]),
    "loop over fields": ("bags: darray[Bag_N]", ["for {items, value} in bags:", "    USE"]),
    "loop over a Seq": ("row: Row_N", ["for value in row:", "    USE"]),
    "loop over an Iterable": ("walk: Walk_N", ["for value in walk:", "    USE"]),
    "for mutable": ("items: mutable darray[T]", ["for mutable value in items:", "    USE"]),
    "accumulator of a loop": ("items: darray[T]", ["last = for item in items |value: T = EXAMPLE| -> value:", "    value <- item", "    USE"]),
    "accumulator without a type": ("items: darray[T], start: T", ["last = for item in items |value = start| -> value:", "    value <- item", "    USE"]),
    "accumulator of a while": ("count: usize", ["last = while number_of(count) > 9 |value: T = EXAMPLE| -> value:", "    USE"]),
    "is, over a call": ("count: usize", ["if maybe_N(count) is value:", "    USE"]),
    "is, over a name": ("item: T?", ["if item is value:", "    USE"]),
    "is, after and": ("item: T?, count: usize", ["if count > 0 and item is value:", "    USE"]),
    "is, over a choice": ("item: T?, count: usize", ["if (item if count > 1 else null) is value:", "    USE"]),
    "is, in a while": ("count: usize", ["while maybe_N(count) is value:", "    USE"]),
    "is, a labelled part": ("whole: Case_N", ["if whole is Case_N.Both(value: value, _):", "    USE"]),
    "is, over an element": ("holder: darray[T?]", ["if holder[0] is value:", "    USE"]),
    "is, a variant": ("box: Box_N", ["if box is Box_N.Full(value):", "    USE"]),
    "is, a nested variant": ("whole: Case_N", ["if whole is Case_N.Both(Box_N.Full(value), _):", "    USE"]),
    "get with else": ("count: usize", ["value = get maybe_N(count) else return", "USE"]),
    "match, an optional": ("item: T?", ["match item:", "    null: pass", "    value:", "        USE"]),
    "match, a variant": ("box: Box_N", ["match box:", "    Box_N.Full(value):", "        USE", "    Box_N.Empty: pass"]),
    "match, a labelled part": ("whole: Case_N", ["match whole:", "    Case_N.Both(value: value, _):", "        USE", "    Case_N.Neither: pass"]),
    "match, a nested variant": ("whole: Case_N", ["match whole:", "    Case_N.Both(Box_N.Full(value), _):", "        USE", "    _: pass"]),
    "match, a struct": ("bag: Bag_N", ["match bag:", "    Bag_N{value, _}:", "        USE"]),
    "match, a renamed field": ("bag: Bag_N", ["match bag:", "    Bag_N{value: value, _}:", "        USE"]),
    "match, a column": ("item: T, count: usize", ["match count, item:", "    1, value:", "        USE", "    _, _: pass"]),
    "match, alternatives": ("item: T, count: usize", ["match count, item:", "    1, value | 2, value:", "        USE", "    _, _: pass"]),
    "match, a variant in a column": ("box: Box_N, count: usize", ["match count, box:", "    1, Box_N.Full(value):", "        USE", "    _, _: pass"]),
    "match, a call of a tuple": ("count: usize", ["match pair_N():", "    value, _:", "        USE"]),
    "match, over an element": ("boxes: darray[Box_N]", ["match boxes[0]:", "    Box_N.Full(value):", "        USE", "    _: pass"]),
    "catch, the value": ("count: usize", ["catch risky_N(count):", "    value:", "        USE", "        AFTER", "    error _: pass"]),
    "catch, a part of the error": ("count: usize", ["catch risky_N(count):", "    result: pass", "    Fault_N.Broken(value):", "        USE", "        AFTER"]),
    "try with else": ("count: usize", ["value = try risky_N(count) else EXAMPLE", "USE"]),
    "inferred from a name": ("item: T", ["value = item", "USE"]),
    "inferred from a call": ("count: usize", ["value = one_N()", "USE"]),
    "inferred from a field": ("bag: Bag_N", ["value = bag.value", "USE"]),
    "inferred from an element": ("items: darray[T]", ["value = items[0]", "USE"]),
    "inferred from a choice": ("item: T, count: usize", ["value = item if count > 1 else EXAMPLE", "USE"]),
    "inferred from a match": ("item: T, count: usize", ["value = match count:", "    1: item", "    _: EXAMPLE", "USE"]),
    "a part of a tuple": ("count: usize", ["value, other = pair_N()", "USE"]),
    "let, a struct": ("bag: Bag_N", ["let Bag_N{items, value} = bag", "USE"]),
    "inferred from a block": ("item: T", ["value =", "    inner = item", "    inner", "USE"]),
    "inferred from a loop": ("items: darray[T]", ["value = for item in items |last: T = EXAMPLE| -> last:", "    last <- item", "USE"]),
    "a loop name in a loop": ("items: darray[T], counts: darray[usize]", ["for value in items:", "    for count in counts:", "        USE"]),
}

# What the uses ask for: WANTED is the type, TAKES a function with a parameter of it, START a value
# of it, and HOLDER a struct with `value` as its field of that type.
ENUM_WANTED = {"WANTED": "Shape", "TAKES": "takes", "START": "Shape.Nothing", "HOLDER": "Holder{shape: value, count: 1}"}
NUMBER_WANTED = {"WANTED": "usize", "TAKES": "number_of", "START": "0", "HOLDER": "Holder{shape: Shape.Nothing, count: value}"}

# The uses of `value`, as lines, each with what the function gives.
USES = {
    "argument": (["_ = TAKES(value)"], "void"),
    "returned": (["return value"], "WANTED"),
    "field": (["kept: Holder = HOLDER"], "void"),
    "element": (["kept: darray[WANTED] = [value]"], "void"),
    "push": (["kept: mutable darray[WANTED] = []", "kept.push(value)"], "void"),
    "local": (["kept: WANTED = value"], "void"),
    "store": (["kept: mutable WANTED = START", "kept <- value"], "void"),
}

# Names that live within one expression, with the uses that an expression can have.
EXPRESSIONS = {
    "comprehension": ("items: darray[T]", "[USE for value in items]"),
    "comprehension over a view": ("items: view[T]", "[USE for value in items]"),
    "comprehension over a call": ("count: usize", "[USE for value in made_N()]"),
    "comprehension with enumerate": ("items: darray[T]", "[USE for place, value in items.enumerate()]"),
    "comprehension with zip": ("items: darray[T], counts: darray[usize]", "[USE for count, value in counts.zip(items)]"),
    "comprehension over a dict": ("table: dict[usize, T]", "[USE for key, value in table]"),
    "comprehension, the second for": ("rows: darray[darray[T]]", "[USE for row in rows for value in row]"),
    "comprehension, the condition": ("items: darray[T]", "[1 for value in items if USE == 1]"),
    "comprehension, a name of the condition": ("items: darray[T?]", "[USE for item in items if item is value]"),
    "any": ("items: darray[T]", "any value in items where USE == 1"),
    "all": ("items: darray[T]", "all value in items where USE == 1"),
    "all with enumerate": ("items: darray[T]", "all place, value in items.enumerate() where USE == 1"),
    "fold": ("items: darray[T]", "(sum + USE for value in items with sum: i64 = 0)"),
    "fold with enumerate": ("items: darray[T]", "(sum + USE for place, value in items.enumerate() with sum: i64 = 0)"),
    "is, in the same condition": ("item: T?", "(1 if item is value and USE == 1 else 0)"),
    "is, in a choice": ("item: T?", "(USE if item is value else 0)"),
    "lambda without types": ("count: usize", "sum_of(fn(value) -> i64 => USE)"),
    "lambda": ("count: usize", "sum_of(fn(value: T) -> i64 => USE)"),
}
EXPRESSION_USES = {
    "argument": "TAKES(value)",
    "field": "held(HOLDER)",
}

# A default value, as the lines that declare it.
DEFAULTS = {
    "a parameter": ["def case_NUMBER(kept: WANTED = EXAMPLE) -> void: pass"],
    "a field": ["struct Case_NUMBER:", "    kept: WANTED = EXAMPLE"],
}

# How many combinations the check still does not refuse, for each source. Empty means none.
UNKNOWN = {}


def fits(source, kind):
    """Whether KIND can be hashed where SOURCE needs it."""
    hashed = "set" in source or source in ("key of a dict", "one name for a dict")
    return not hashed or kind in HASHED


def wanted_by_uses(kind):
    """What the uses of a value of KIND ask for: a type that KIND is not."""
    return NUMBER_WANTED if kind == "Shape" else ENUM_WANTED


def filled(text, kind):
    for name, meaning in wanted_by_uses(kind).items():
        text = re.sub(rf"\b{name}\b", meaning, text)
    text = text.replace("EXAMPLE", KINDS[kind])
    text = re.sub(r"\b(\w+)_N\b", rf"\1_{kind}", text)
    return re.sub(r"\bT\b", kind, text)


def program(kind):
    """The functions for KIND, and for each its name with the first line and the line of the use."""
    lines = (COMMON + filled(HELPERS, kind)).splitlines()
    lines += [f"def sum_of(action: fn({kind}) -> i64) -> i64: 0", ""]
    cases = []
    for source, (parameters, body) in STATEMENTS.items():
        if not fits(source, kind):
            continue
        for use, (used, result) in USES.items():
            lines.append(filled(f"def case_{len(cases)}({parameters}) -> {result}:", kind))
            start = len(lines) + 1
            for line in body:
                indentation = len(line) - len(line.lstrip())
                if line.strip() == "USE":
                    lines += [" " * (4 + indentation) + filled(part, kind) for part in used]
                    used_at = len(lines)
                elif line.strip() == "AFTER":
                    # A block that ends with a call or a store gives a value, which this one has not.
                    lines += [] if use == "returned" else [" " * (4 + indentation) + "pass"]
                else:
                    if result == "WANTED":
                        line = line.replace("else return", "else return START")
                    lines.append("    " + filled(line, kind))
            if result == "WANTED" and body[-1] != "USE":
                lines.append(filled("    START", kind))
            lines.append("")
            cases.append((source, use, start, used_at))
    for source, (parameters, expression) in EXPRESSIONS.items():
        for use, used in EXPRESSION_USES.items():
            result = "darray[i64]" if expression[0] == "[" else "bool" if source[:3] in ("any", "all") else "i64"
            lines.append(filled(f"def case_{len(cases)}({parameters}) -> {result}:", kind))
            lines.append("    " + filled(expression.replace("USE", used), kind))
            cases.append((source, use, len(lines), len(lines)))
            lines.append("")
    for place, declaration in DEFAULTS.items():
        lines += [filled(line.replace("NUMBER", str(len(cases))), kind) for line in declaration]
        cases.append(("a default value", place, len(lines), len(lines)))
        lines.append("")
    return "\n".join(lines) + "\n", cases


def main():
    options = [argument for argument in sys.argv[1:] if argument.startswith("--")]
    given = [argument for argument in sys.argv[1:] if not argument.startswith("--")]
    compiler = given[0] if given else os.environ.get("ELISAC", str(ROOT / "bin/elisac-stage1"))
    unknown, wrong, total = Counter(), [], 0
    with tempfile.TemporaryDirectory(prefix="types-of-names-") as folder:
        for kind in KINDS:
            text, cases = program(kind)
            wanted = wanted_by_uses(kind)["WANTED"]
            # The compiler names a file by its real path, and a temporary folder may be a link.
            source_file = Path(folder).resolve() / f"{kind}.elisa"
            source_file.write_text(text)
            result = subprocess.run([compiler, "-emit", "check", str(source_file)], capture_output=True, text=True, timeout=300)
            messages = {}
            for line in (result.stdout + result.stderr).splitlines():
                found = re.match(rf"{re.escape(str(source_file))}:(\d+)[^ ]* (.*)", line)
                if found and "warning:" not in line:
                    messages.setdefault(int(found[1]), []).append(found[2])
            expected = set()
            for source, use, start, line in cases:
                total += 1
                expected.update(range(start, line + 1))
                said = messages.get(line, [])
                # A literal has no type of its own to name.
                named = [wanted] if source == "a default value" else [wanted, kind]
                if any(all(re.search(rf"\b{name}\b", message) for name in named) for message in said):
                    others = [message for at in range(start, line) for message in messages.get(at, [])]
                    said = others
                    if not others:
                        continue
                if said:
                    wrong.append(f"{kind}, {source}, {use}: {said[0]}")
                else:
                    unknown[source] += 1
                    if "--list" in options:
                        print(f"unknown: {kind}, {source}, {use}")
            for line in sorted(set(messages) - expected):
                wrong.append(f"{kind}, line {line} `{text.splitlines()[line - 1].strip()}`: {messages[line][0]}")
    for text in wrong[:40]:
        print(f"types of names smoke FAIL: {text}", file=sys.stderr)
    changed = {source: (UNKNOWN.get(source, 0), unknown[source]) for source in {*UNKNOWN, *unknown} if UNKNOWN.get(source, 0) != unknown[source]}
    for source, (before, now) in sorted(changed.items()):
        print(f"types of names smoke FAIL: {source}: {now} combinations are not refused, {before} are expected", file=sys.stderr)
    if wrong or changed:
        print(f"types of names smoke FAIL: {total} combinations, {sum(unknown.values())} not refused, {len(wrong)} with another message", file=sys.stderr)
        return 1
    print(f"types of names smoke OK: {total} combinations, {sum(unknown.values())} of unknown type")
    return 0


if __name__ == "__main__":
    sys.exit(main())
