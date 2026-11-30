"""Versioned typing imports and buffer annotations for Python interfaces."""
from __future__ import annotations

import re
import keyword

NUMERIC_ELEMENTS = frozenset({
    "i8", "i16", "i32", "i64", "int", "isize", "u8", "u16", "u32", "u64",
    "usize", "uintptr", "f32", "f64",
})


def numeric_view(type_name: str) -> bool:
    """Match the fixed-width numeric views accepted by the native buffer bridge."""
    return (type_name.startswith("view[") and type_name.endswith("]")
            and type_name[5:-1] in NUMERIC_ELEMENTS)


def uses_buffers(manifest: dict) -> bool:
    """Find numeric views in input signatures and generated record protocols."""
    types = [parameter.get("type", "") for function in manifest.get("functions", [])
             for parameter in function.get("parameters", [])]
    types += [field.get("type", "") for record in manifest.get("structs", [])
              for field in record.get("fields", [])]
    writable = any(parameter.get("mutable") for function in manifest.get("functions", [])
                   for parameter in function.get("parameters", []))
    return writable or any(f"view[{element}]" in type_name
               for type_name in types for element in NUMERIC_ELEMENTS)


def buffer_imports(module_alias: str, checking_alias: str) -> list[str]:
    """Use the standard protocol, with its official backport for older typing tools.

    Deferred annotations make the backport a type-checking import rather than a
    dependency when a stub is executed on an older interpreter.
    """
    return [
        "if sys.version_info >= (3, 12):",
        f"    import collections.abc as {module_alias}",
        f"elif {checking_alias}:",
        f"    import typing_extensions as {module_alias}",
        "",
    ]


def compatibility_imports(checking_alias: str, optional_alias: str | None = None) -> list[str]:
    """Use the real NotRequired marker; never manufacture a substitute class."""
    standard = (f"    import typing as {optional_alias}" if optional_alias
                else "    from typing import NotRequired")
    backport = (f"    import typing_extensions as {optional_alias}" if optional_alias
                else "    from typing_extensions import NotRequired")
    return [
        f"from typing import TYPE_CHECKING as {checking_alias}",
        "import sys",
        "if sys.version_info >= (3, 11):",
        standard,
        f"elif {checking_alias}:",
        backport,
        "",
    ]

def writable_input_records(structs):
    """Include enclosing records whose input mapping differs from its output."""
    records = {record["name"] for record in structs
               if any(field.get("mutable") for field in record.get("fields", []))}
    parents = {}
    for record in structs:
        for field in record.get("fields", []):
            for name in re.findall(r"[A-Za-z_][A-Za-z_0-9]*", field.get("type", "")):
                parents.setdefault(name, set()).add(record["name"])
    pending = list(records)
    while pending:
        new = parents.get(pending.pop(), set()) - records
        records.update(new)
        pending.extend(new)
    return records


def typed_dict_class_safe(name: str, fields: list[dict]) -> bool:
    """Whether a TypedDict can use the readable class-body spelling."""
    if not name.isidentifier() or keyword.iskeyword(name):
        return False
    return all(
        isinstance(field.get("name"), str)
        and field["name"].isidentifier()
        and not keyword.iskeyword(field["name"])
        for field in fields
    )


def _identifiers(value: object) -> set[str]:
    """Every identifier in the type strings of a manifest entry; what an entry is called is not a type."""
    if isinstance(value, str):
        return set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", value))
    if isinstance(value, dict):
        return set().union(*(_identifiers(part) for key, part in value.items() if key not in ("name", "library")))
    if isinstance(value, list):
        return set().union(*map(_identifiers, value)) if value else set()
    return set()


def interface_structs(manifest: dict) -> list:
    """The records that belong in the stub, in their declared order.

    The unit's own records are all declared. A record of a library the unit includes is
    part of the interface only where an export names it, directly or through the fields
    of a record already kept.
    """
    records = [record for record in manifest.get("structs", []) if isinstance(record, dict)]
    named = _identifiers(manifest.get("functions", [])) | _identifiers(manifest.get("constants", []))
    kept = {position for position, record in enumerate(records) if not record.get("library")}
    for position in kept:
        named |= _identifiers(records[position].get("fields", []))
    grew = True
    while grew:
        grew = False
        for position, record in enumerate(records):
            name = record.get("name", "")
            if position in kept or not _identifiers(name) & named:
                continue
            kept.add(position)
            named |= _identifiers(record.get("fields", []))
            grew = True
    return [record for position, record in enumerate(records) if position in kept]

