#!/usr/bin/env python3
"""A stub declares the unit's own records, and a library's records only where an export reaches them."""
from pymodule_pyi import render


def library(name, fields):
    return {"name": name, "library": "true", "fields": fields}


manifest = {"structs": [
    library("Unused", [{"name": "values", "type": "view[f32]"}]),
    library("Inner", [{"name": "weight", "type": "f32"}]),
    library("Outer", [{"name": "Unused", "type": "darray[Inner]"}]),
    library("Returned", [{"name": "count", "type": "usize"}]),
    library("Held", [{"name": "count", "type": "usize"}]),
    {"name": "Own", "fields": [{"name": "held", "type": "Held"}]},
], "functions": [{"name": "Unused_step", "parameters": [{"name": "Unused", "type": "Outer"}],
                  "return": "Returned?"}]}
stub = render(manifest)
for kept in ("class Outer", "class Inner", "class Returned", "class Own", "class Held"):
    assert kept in stub, f"{kept} belongs to the interface and must be declared"
# A library record that only shares its name with a parameter, a field or part of a function name is not reached.
assert "class Unused" not in stub
# Its numeric view was the only one, so the buffer import goes with it.
assert "_elisa_buffers" not in stub
print("stub interface pruning passed")
