"""Calls the parallel-safety audit can prove to be pure reads.

The audit cannot always infer a receiver's type. Two kinds of method call are still pure
reads then, because nothing in the compiler or its standard library could take them over:
a numeric conversion that no function and no __cast__ hook provides, and a built-in
container read whose every source definition is itself a plain read.
"""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "src")
STANDARD_LIBRARY = os.path.join(ROOT, "elisacore_std")

INCLUDE_RE = re.compile(r'^\s*include\s+"([^"\n]+)"', re.M)

CAST_HOOK_RE = re.compile(r"^\s*def\s+__cast__\s*(?:\[[^\]]*\])?\s*\((?:[^()]|\([^()]*\))*\)\s*->\s*([^\s:]+(?:::[^\s:]+)*)", re.M)
_cast_hook_targets = None


def included_path(including_file, name):
    """The file that `include "NAME"` in INCLUDING_FILE means."""
    for prefix in ("std:", "@std/"):
        if name.startswith(prefix):
            return os.path.join(STANDARD_LIBRARY, name[len(prefix):])
    return os.path.normpath(os.path.join(os.path.dirname(including_file), name))


def compiled_sources():
    """The text of every compiler source and of every standard library file they include,
    directly or through another. The rest of the library is not part of the compiler, so
    nothing it defines can take over a call there."""
    pending = [os.path.join(directory, name) for directory, _dirs, files in os.walk(SRC)
               for name in files if name.endswith(".elisa")]
    seen = set(pending)
    while pending:
        path = pending.pop()
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        yield text
        for name in INCLUDE_RE.findall(text):
            included = included_path(path, name)
            if included not in seen and os.path.isfile(included):
                seen.add(included)
                pending.append(included)


def cast_hook_target_types():
    """Every type a __cast__ hook returns, and every numeric conversion name some function
    is called, across the compiler and the standard library files it includes.

    A numeric conversion method outside this set can only be the built-in conversion, so
    the audit can treat it as a pure read of its receiver.
    """
    global _cast_hook_targets
    if _cast_hook_targets is None:
        # Imported here: semantic_parallel_gen imports this module.
        from semantic_parallel_gen import BUILTIN_NUMERIC_CAST_METHODS
        numeric_method_definition = re.compile(r"^\s*def\s+(" + "|".join(sorted(BUILTIN_NUMERIC_CAST_METHODS)) + r")\b", re.M)
        targets = set()
        for text in compiled_sources():
            if "__cast__" in text:
                targets.update(match.rsplit("::", 1)[-1].rstrip("&?") for match in CAST_HOOK_RE.findall(text))
            # A function named like a conversion takes over the method call.
            targets.update(numeric_method_definition.findall(text))
        _cast_hook_targets = targets
    return _cast_hook_targets


# Built-in container methods that only read their receiver. A source or standard-library
# definition of the same name takes over the call when its receiver type matches, so one
# counts as a read only while every such definition is itself a plain read (see below).
READ_ONLY_CONTAINER_METHODS = {"get"}
_read_only_methods = None


def read_only_receiver_methods():
    """READ_ONLY_CONTAINER_METHODS whose every definition takes no mutable parameter and
    declares no global or write effect, in the compiler and its standard library."""
    global _read_only_methods
    if _read_only_methods is None:
        unsafe = set()
        definition = re.compile(r"^\s*def\s+(\w+)\s*(?:\[[^\]]*\])?\s*\(([^\n]*)$", re.M)
        for base in (SRC, os.path.join(ROOT, "elisacore_std")):
            for directory, _dirs, files in os.walk(base):
                for name in files:
                    if not name.endswith(".elisa"):
                        continue
                    with open(os.path.join(directory, name), encoding="utf-8") as handle:
                        text = handle.read()
                    for match in definition.finditer(text):
                        method, signature = match.group(1), match.group(2)
                        if method not in READ_ONLY_CONTAINER_METHODS:
                            continue
                        if base == SRC or re.search(r"\b(?:mutable|lmut)\b|\bGlobal\b|\bWrite\b", signature):
                            unsafe.add(method)
        _read_only_methods = READ_ONLY_CONTAINER_METHODS - unsafe
    return _read_only_methods
