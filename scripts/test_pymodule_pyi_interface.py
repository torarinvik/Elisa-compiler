#!/usr/bin/env python3
"""A stub lists only the records its exports can reach, not every record the unit compiles."""
from pymodule_pyi import render

manifest = {"structs": [
    {"name": "Unused", "fields": [{"name": "values", "type": "view[f32]"}]},
    {"name": "Inner", "fields": [{"name": "weight", "type": "f32"}]},
    {"name": "Outer", "fields": [{"name": "Unused", "type": "darray[Inner]"}]},
    {"name": "Returned", "fields": [{"name": "count", "type": "usize"}]},
], "functions": [{"name": "Unused_step", "parameters": [{"name": "Unused", "type": "Outer"}],
                  "return": "Returned?"}]}
stub = render(manifest)
for kept in ("class Outer", "class Inner", "class Returned"):
    assert kept in stub, f"{kept} is reachable from an export and must be declared"
# A record that only shares its name with a parameter, a field or part of a function name is not reached.
assert "class Unused" not in stub
# Its numeric view was the only one, so the buffer import goes with it.
assert "_elisa_buffers" not in stub
assert "class" not in render({"structs": manifest["structs"], "functions": []}).replace("class ElisaError", "")
print("stub interface pruning passed")
