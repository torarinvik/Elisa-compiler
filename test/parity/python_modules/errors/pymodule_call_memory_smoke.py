"""Every kind of result with every kind of error, with and without a class value that grows.

`write FILE` writes the module, in which each function builds a list on its way; `run` calls every
function twice, once for its result and once for its error. The wrapper has to hand the function the
memory that it builds in, whatever the combination, and to copy from that memory before it is freed.
"""
import sys

ERRORS = {
    "none": ("", ""),
    "plain": ("Plain", "Plain.Refused"),
    "number": ("Numbered", "Numbered.Refused(given)"),
    "text": ("Told", "Told.Refused(told(given))"),
    "list": ("Listed", "Listed.Refused(listed(given))"),
    "record": ("Recorded", "Recorded.Refused(Named{name: told(given), row: given})"),
    "rows": ("Rowed", "Rowed.Refused(Rows{rows: listed(given)})"),
    "several": ("Twice", "Twice.Refused(given, told(given))"),
    "either": ("Plain, Other", "Other.Refused"),
}
RESULTS = {
    "nothing": ("void", "_ = rows.count", None),
    "integer": ("i64", "rows[0]", 3),
    "fraction": ("f64", "rows[0].f64() + 0.5", 3.5),
    "truth": ("bool", "rows[0] == given", True),
    "text": ("sview", "told(given)", "told 3"),
    "numbers": ("darray[i64]", "rows", [3, 2]),
    "mapping": ("dict[i64, i64]", "mapped(rows[0], rows[1]) can Global{Read,Write}", {3: 2}),
    "members": ("set[i64]", "members(rows[0], rows[1])", {3, 2}),
    "sizes": ("Sizes", "Sizes{row: rows[0], count: rows.count.i64()}", {"row": 3, "count": 2}),
    "named": ("Named", "Named{name: told(given), row: rows[0]}", {"name": "told 3", "row": 3}),
    "kept_rows": ("Rows", "Rows{rows: rows}", {"rows": [3, 2]}),
    "maybe": ("i64?", "rows[0]", 3),
    "maybe_sizes": ("Sizes?", "Sizes{row: rows[0], count: 1}", {"row": 3, "count": 1}),
}
PAYLOADS = {"number": 9, "text": "told 9", "list": [9, 2], "record": {"name": "told 9", "row": 9}, "rows": {"rows": [9, 2]}, "several": (9, "told 9")}
HEAD = '''include "std:collections.elisa"

struct Table:
    numbers: mutable darray[i64]

struct Kept:
    memory: owned region
    table: mutable Table @memory

struct Sizes:
    row: i64
    count: i64

struct Named:
    name: sview
    row: i64

struct Rows:
    rows: darray[i64]

error Plain:
    Refused

error Other:
    Refused

error Numbered:
    Refused(value: i64)

error Told:
    Refused(text: sview)

error Listed:
    Refused(rows: darray[i64])

error Recorded:
    Refused(record: Named)

error Rowed:
    Refused(record: Rows)

error Twice:
    Refused(value: i64, text: sview)

def create() -> Kept can[Memory.Allocate]:
    region memory(4096)
    Kept{memory: move memory, table: Table{numbers: []}}

def length(kept: Kept&) -> i64:
    kept.table.numbers.count.i64()

def counted(table: mutable Table&, values: view[i64]) -> i64 can[Memory.Allocate]:
    table.numbers.push(values.len.i64())
    table.numbers.count.i64()

def listed(given: i64) -> darray[i64] can[Memory.Allocate]:
    [given, 2]

def mapped(key: i64, value: i64) -> dict[i64, i64] can[Memory.Allocate, Abort.Panic]:
    found: mutable dict[i64, i64] = {}
    found <- found.put(key, value) can Global{Read,Write}
    found

def members(first: i64, second: i64) -> set[i64] can[Memory.Allocate, Abort.Panic]:
    found: mutable set[i64] = {}
    found.add(first)
    found.add(second)
    found

def told(given: i64) -> sview:
    "told 9" if given == 9 else "told 3"
'''


def functions():
    for held in ("free", "held"):
        for error in ERRORS:
            for result in RESULTS:
                yield f"{held}_{error}_{result}", held == "held", error, result


def write(path):
    parts = [HEAD]
    for name, held, error, result in functions():
        errors, raised = ERRORS[error]
        given, value, _ = RESULTS[result]
        lines = [f"def {name}({'kept: mutable Kept&, ' if held else ''}given: i64) -> {given}"
                 f"{f' error[{errors}]' if errors else ''} can[Memory.Allocate, Abort.Panic]:"]
        lines += [f"    raise {raised} if given > 5"] if errors else []
        lines += ["    rows: darray[i64] = listed(given)"]
        lines += ["    _ = counted(&kept.table, rows[:])"] if held else []
        parts.append("\n".join([*lines, f"    {value}", ""]))
    parts.append("export pymodule call_memory:\n    class Kept = Kept\n    fn create\n    fn length")
    parts += [f"    fn {name}" for name, *_ in functions()]
    with open(path, "w", encoding="utf-8") as file:
        file.write("\n".join(parts) + "\n")


def run():
    import call_memory as module

    kept = module.create()
    grown = 0
    for name, held, error, result in functions():
        function = getattr(module, name)
        own = (kept,) if held else ()
        for _ in range(3):
            assert function(*own, 3) == RESULTS[result][2], (name, function(*own, 3))
            grown += held
            if not ERRORS[error][0]:
                continue
            try:
                found = function(*own, 9)
            except module.ElisaError as raised:
                family = "Other" if error == "either" else ERRORS[error][0]
                assert type(raised).__name__ == family and raised.variant == "Refused", (name, repr(raised))
                payload = raised.payload
                expected = PAYLOADS.get(error)
                if error == "several":
                    payload = tuple(value for part, value in payload.items() if part != "variant")
                assert payload == expected, (name, payload)
            else:
                raise AssertionError((name, found))
    assert module.length(kept) == grown, (module.length(kept), grown)
    print(f"{len(list(functions()))} functions")


if __name__ == "__main__":
    write(sys.argv[2]) if sys.argv[1] == "write" else run()
