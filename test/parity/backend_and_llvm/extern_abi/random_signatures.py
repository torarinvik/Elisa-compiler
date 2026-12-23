"""Write an Elisa program and a C file that call each other through random signatures.

usage: random_signatures.py DIRECTORY SEED FIRST COUNT [plain]

DIRECTORY gets `calls.elisa` and `calls.c`. For each signature, values cross in every way that
a program has: Elisa calls a C function by its name and as a function value, C calls an
exported function of Elisa and one that it was given as a callback. Whoever receives a value
compares it with the one that was sent, and `note` prints each that differs.

The first signatures are not random: they put one to four views after each number of integers
or floating point numbers from none to nine, so that every register is once the last free one.
With `plain` there are only views and numbers of up to 64 bits.
"""
from __future__ import annotations

import random
import sys
from dataclasses import dataclass
from pathlib import Path

INTEGERS = {"i8": "int8_t", "u8": "uint8_t", "i16": "int16_t", "u16": "uint16_t", "i32": "int32_t", "u32": "uint32_t", "i64": "int64_t", "u64": "uint64_t"}
NARROW = ("i8", "u8", "i16", "u16")
FLOATS = {"f32": "float", "f64": "double"}
SCALARS = {**INTEGERS, **FLOATS, "bool": "bool"}
# Only outside structs: C aligns them to 16 bytes, further than a struct may be here.
WIDE = {"i128": "__int128", "u128": "unsigned __int128"}
VIEWED = ["i32", "f32", "f64", "u8"]
# More than any machine passes in registers, of one kind and of both.
MOST_ARGUMENTS = 14
MOST_BEFORE, MOST_VIEWS = 9, 4
PLACED = 2 * (MOST_BEFORE + 1) * MOST_VIEWS
PLAIN = [*NARROW, "bool", "i32", "u32", "i64", "u64", "f32", "f64"]
VIEW_ITEMS = 6
WAYS = ["c function", "c function value", "c calls export", "c calls callback"]


@dataclass(frozen=True)
class Struct:
    name: str
    fields: tuple[tuple[str, object, int], ...]  # name, scalar or Struct, items (0: no array)


@dataclass(frozen=True)
class View:
    item: str


def random_struct(rng: random.Random, name: str, known: list[Struct]) -> Struct:
    # Of one kind in half of them: those of only floats have rules of their own.
    kinds = rng.choice([list(SCALARS), ["f32"], ["f64"], ["i32", "f32"], ["f32", "f64"], ["i64", "f64"]])
    fields = []
    for index in range(rng.choice([1, 1, 2, 2, 2, 3, 3, 4, 5, 9])):
        nested = [struct for struct in known if len(struct.fields) < 3]
        kind = rng.choice(nested) if nested and rng.random() < 0.1 else rng.choice(kinds)
        items = rng.choice([2, 3]) if isinstance(kind, str) and rng.random() < 0.12 else 0
        fields.append((f"f{index}", kind, items))
    return Struct(name, tuple(fields))


def random_type(rng: random.Random, structs: list[Struct], result: bool) -> object:
    choice = rng.random()
    if choice < 0.35:
        return rng.choice(structs)
    if choice < 0.5 and not result:
        return View(rng.choice(VIEWED))
    return rng.choice([*INTEGERS, *WIDE] if rng.random() < 0.6 else [*FLOATS, "bool"])


def random_plain(rng: random.Random, result: bool) -> object:
    return View(rng.choice(VIEWED)) if rng.random() < 0.3 and not result else rng.choice(PLAIN)


def placed_views(signature: int) -> list[object]:
    """Numbers, then views, then one more number of each kind, which is wrong if a view was."""
    kind = ["i64", "f64"][signature % 2]
    before, views = divmod(signature // 2, MOST_VIEWS)
    return [kind] * before + [View(VIEWED[index]) for index in range(views + 1)] + ["i64", "f64"]


def random_value(rng: random.Random, kind: object) -> object:
    if isinstance(kind, Struct):
        return [[random_value(rng, field) for _ in range(items)] if items else random_value(rng, field) for _, field, items in kind.fields]
    if isinstance(kind, View):
        return rng.randint(1, VIEW_ITEMS)
    if kind == "bool":
        return rng.random() < 0.5
    if kind in FLOATS:
        return rng.randint(-4000, 4000) / 8
    # C has no literal of more than 64 bits.
    bits = min(int(kind[1:]), 64)
    low, high = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if kind[0] == "i" else (0, (1 << min(bits, 63)) - 1)
    # The most negative number has no literal of its own type in C.
    return rng.choice([rng.randint(low + 1, high), high, low + 1])


def elisa_type(kind: object) -> str:
    return kind.name if isinstance(kind, Struct) else f"view[{kind.item}]" if isinstance(kind, View) else kind


def c_type(kind: object) -> str:
    return kind.name if isinstance(kind, Struct) else {**SCALARS, **WIDE}[kind]


def elisa_value(kind: object, value: object) -> str:
    if isinstance(kind, Struct):
        parts = [f"{name}: " + ("[" + ", ".join(elisa_value(field, item) for item in part) + "]" if items else elisa_value(field, part)) for (name, field, items), part in zip(kind.fields, value)]
        return f"{kind.name}{{{', '.join(parts)}}}"
    if isinstance(kind, View):
        return f"items_{kind.item}[0:{value}]"
    return str(value).lower() if kind == "bool" else str(value)


def elisa_passed(kind: object, value: object) -> str:
    """VALUE as Elisa passes or returns it. A narrow integer is cut from a wider number that no
    optimiser knows, so the rest of its register is not what C relies on until it is extended."""
    if kind not in NARROW:
        return elisa_value(kind, value)
    return f"unknown({value + 5 * 2 ** int(kind[1:])}).{kind}()"


def c_value(kind: object, value: object) -> str:
    if isinstance(kind, Struct):
        parts = ["{" + ", ".join(c_value(field, item) for item in part) + "}" if items else c_value(field, part) for (_, field, items), part in zip(kind.fields, value)]
        return f"({kind.name}){{{', '.join(parts)}}}"
    if isinstance(kind, View):
        return f"items_{kind.item}, {value}"
    if kind == "bool":
        return str(value).lower()
    if kind in FLOATS:
        return f"{value}f" if kind == "f32" else str(value)
    return f"{value}ull" if kind[0] == "u" else f"{value}ll"


def differences(kind: object, value: object, place: str, in_c: bool) -> list[str]:
    """Conditions, one for each number in PLACE, that hold where it is not VALUE."""
    literal = c_value if in_c else elisa_value
    if isinstance(kind, Struct):
        found = []
        for (name, field, items), part in zip(kind.fields, value):
            for index, item in enumerate(part if items else [part]):
                found += differences(field, item, f"{place}.{name}[{index}]" if items else f"{place}.{name}", in_c)
        return found
    if isinstance(kind, View):
        length = f"{place}_length" if in_c else f"{place}.count"
        last = f"items_{kind.item}[{value - 1}]"
        return [f"{length} != {value}", f"{place}[{value - 1}] != {last}"]
    # A comparison of its own width would not show what stands above a narrow number.
    held = f"unknown({place})" if in_c and kind in NARROW else place
    return [f"{held} != {literal(kind, value)}"]


def c_parameters(kinds: list[object]) -> str:
    named = [f"const {SCALARS[kind.item]} *a{index}, size_t a{index}_length" if isinstance(kind, View) else f"{c_type(kind)} a{index}" for index, kind in enumerate(kinds)]
    return ", ".join(named) or "void"


def viewed_items(item: str) -> list[object]:
    return [index * 3 + 1 if item in INTEGERS else index * 1.5 + 0.25 for index in range(VIEW_ITEMS)]


def write_calls(directory: Path, seed: int, first: int, count: int, plain: bool) -> None:
    rng = random.Random(f"{seed}/{first}")
    structs: list[Struct] = []
    for index in range(0 if plain else max(8, count // 4)):
        structs.append(random_struct(rng, f"S{index}", structs))
    elisa, c, calls, exports = [], [], [], []
    for struct in structs:
        elisa.append(f"struct {struct.name} layout(c):")
        elisa += [f"    {name}: " + (f"array[{elisa_type(kind)}, {items}]" if items else elisa_type(kind)) for name, kind, items in struct.fields]
        elisa.append("")
        c.append(f"typedef struct {{ {' '.join(f'{c_type(kind)} {name}' + (f'[{items}]' if items else '') + ';' for name, kind, items in struct.fields)} }} {struct.name};")
    elisa.append("extern note(way: i32, signature: i32, argument: i32) -> void")
    elisa.append("extern unknown(value: i64) -> i64")
    elisa.append("extern call_exports() -> void")
    elisa.append("extern mistakes() -> i32\n")
    for item in VIEWED:
        elisa.append(f"const items_{item}: array[{item}, {VIEW_ITEMS}] = [{', '.join(map(str, viewed_items(item)))}]")
        c.append(f"static const {SCALARS[item]} items_{item}[] = {{{', '.join(map(str, viewed_items(item)))}}};")
    elisa.append("")
    for signature in range(first, first + count):
        random_one = lambda result: random_plain(rng, result) if plain else random_type(rng, structs, result)
        kinds = placed_views(signature) if signature < PLACED else [random_one(False) for _ in range(rng.randint(0, MOST_ARGUMENTS))]
        values = [random_value(rng, kind) for kind in kinds]
        result = random_one(True)
        returned = random_value(rng, result)
        parameters = ", ".join(f"a{index}: {elisa_type(kind)}" for index, kind in enumerate(kinds))
        function_type = f"fn({', '.join(map(elisa_type, kinds))}) -> {elisa_type(result)}"
        elisa_values = ", ".join(map(elisa_passed, kinds, values))
        c_values = ", ".join(map(c_value, kinds, values))
        c_result = c_type(result)

        def notes(way: int, in_c: bool) -> list[str]:
            """The statements with which a callee compares its arguments."""
            lines = []
            for index, (kind, value) in enumerate(zip(kinds, values)):
                condition = (" || " if in_c else " or ").join(differences(kind, value, f"a{index}", in_c))
                call = f"note({way}, {signature}, {index})"
                lines.append(f"    if ({condition}) {call};" if in_c else f"    {call} if {condition}")
            return lines

        def result_note(way: int, place: str, in_c: bool) -> str:
            condition = (" || " if in_c else " or ").join(differences(result, returned, place, in_c))
            call = f"note({way}, {signature}, -1)"
            return f"    if ({condition}) {call};" if in_c else f"    {call} if {condition}"

        # The C function counts the calls by its name and through a value alike, as way 0.
        elisa += [
            # With and without the convention, which says how a view is declared to LLVM.
            f"{'@callconv(c)' + chr(10) if signature % 3 else ''}extern take_{signature}({parameters}) -> {elisa_type(result)}",
            f"extern call_{signature}(action: {function_type}) -> void",
            f"def exported_{signature}({parameters}) -> {elisa_type(result)}:", *notes(2, False), f"    {elisa_passed(result, returned)}\n",
            f"def called_{signature}({parameters}) -> {elisa_type(result)}:", *notes(3, False), f"    {elisa_passed(result, returned)}\n",
            f"export fn export_{signature}({parameters}) -> {elisa_type(result)} = exported_{signature}\n",
            f"def pass_{signature}():",
            f"    direct: {elisa_type(result)} = take_{signature}({elisa_values})", result_note(0, "direct", False),
            f"    action: {function_type} = take_{signature}",
            f"    indirect: {elisa_type(result)} = action({elisa_values})", result_note(1, "indirect", False),
            f"    call_{signature}(called_{signature})\n",
        ]
        c += [
            f"{c_result} take_{signature}({c_parameters(kinds)}) {{", *notes(0, True), f"    return {c_value(result, returned)};\n}}",
            f"void call_{signature}({c_result} (*action)({c_parameters(kinds)})) {{",
            f"    {c_result} got = action({c_values});", result_note(3, "got", True), "}",
            f"extern {c_result} export_{signature}({c_parameters(kinds)});",
        ]
        exports += [f"    {{ {c_result} got = export_{signature}({c_values});", result_note(2, "got", True), "    }"]
        calls.append(f"    pass_{signature}()")
    elisa += ["def main() -> i32:", *calls, "    call_exports()", "    1 if mistakes() > 0 else 0", ""]
    names = ", ".join(f'"{way}"' for way in WAYS)
    head = [
        "#include <stdbool.h>", "#include <stddef.h>", "#include <stdint.h>", "#include <stdio.h>",
        "__attribute__((noinline)) int64_t unknown(int64_t value) { return value; }",
        "static int32_t noted;", "int32_t mistakes(void) { return noted; }",
        f"static const char *const ways[] = {{{names}}};",
        "void note(int32_t way, int32_t signature, int32_t argument) {", "    noted++;",
        '    printf("signature %d, %s: ", signature, ways[way]);',
        '    if (argument < 0) printf("another result\\n");',
        '    else printf("another argument %d\\n", argument);', "}",
    ]
    (directory / "calls.elisa").write_text("\n".join(elisa))
    (directory / "calls.c").write_text("\n".join([*head, *c, "void call_exports(void) {", *exports, "}", ""]))


if __name__ == "__main__":
    write_calls(Path(sys.argv[1]), *map(int, sys.argv[2:5]), plain="plain" in sys.argv[5:])
