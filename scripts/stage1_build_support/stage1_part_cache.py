#!/usr/bin/env python3
"""The rebuild's side of the partition object cache (docs/compiler/partition_object_cache.md).

    stage1_part_cache.py recipe SNAPSHOT       print the digest of the bootstrap compiler's emitter
    stage1_part_cache.py prune FOLDER MAX_MB   keep the most recently used objects, up to MAX_MB

The compiler puts its own settings into every partition's key. `recipe` adds what decides how
the bootstrap compiler in SNAPSHOT (a folder under build/stage1-rebuild) turns a partition's
bitcode into an object, its emitter: the passes Elisa adds to LLVM's, the set-up of the target
machine, the LLVM bridge and the LLVM libraries. Of the Elisa sources it takes the definitions
that the emitter uses, without their comments. The rest of the bootstrap, its code generator
included, only decides the bitcode, which the key holds already, so an edit there keeps every
entry whose bitcode stays the same.
"""
from __future__ import annotations

from collections.abc import Iterable
import hashlib
import json
import os
import re
import sys
import time

# What the compiler runs of its own to turn a partition into an object once it has the key
# (part_cache_compile_missing), and before that to set up the target machine and LLVM's options.
EMITTER_ROOTS = (
    "run_optimization", "part_drop_imports", "emit_object",
    "configure_module_target_for_level", "configure_bounded_unroll", "configure_code_layout")
# Where the definitions stand that these use.
DEFINING_SOURCES = ("src/backend", "elisacore_std")
# Where the compiler's own program begins: what it does not include is no part of the compiler.
PROGRAM = "src/driver/elisac.elisa"
INCLUDE = re.compile(r'^\s*include\s+"([^"]+)"', re.MULTILINE)
# Files of the emitter that are not written in Elisa.
EMITTER_FILES = ("src/backend/llvm_c_api", "scripts/build_stage1_llvm_bridge.sh")
# Where the compiler names a function of the standard library that a program uses without naming
# it, such as the one that lets a list grow: in a text.
NAMING_SOURCES = ("src/backend", "src/parser")
STANDARD_LIBRARY = "elisacore_std"
DEFINITION = re.compile(
    r"^( *)(?:(?:private|public|inline|ghost|static|mutable|packed|linear|const|global|extern) +)*"
    r"(?:def|struct|enum|variant|protocol|type|alias|(?<!^)module|const|global|extern) +"
    r"(?:mutable +)?([A-Za-z_][A-Za-z_0-9]*)", re.MULTILINE)
NAME = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")
NOT_CODE = re.compile(r'"""(?:.|\n)*?"""|"(?:\\.|[^"\\\n])*"|#[^\n]*')
TEXT = re.compile(r'"((?:\\.|[^"\\\n])*)"')
# A cache entry is `<key>.o`; anything else is a staging file, which a build that was killed
# can leave behind. One this old belongs to no running build.
STALE_STAGING_SECONDS = 3600


def files_under(root: str, source: str) -> list[str]:
    """SOURCE, or every file under it when it is a folder, relative to ROOT and in order."""
    start = os.path.join(root, source)
    if os.path.isfile(start):
        return [source]
    return sorted(os.path.relpath(os.path.join(folder, name), root)
                  for folder, _, names in os.walk(start) for name in names)


def names_in(code: str) -> set[str]:
    """Every name CODE uses outside comments and strings."""
    return set(NAME.findall(NOT_CODE.sub(" ", code)))


def names_in_texts(code: str) -> set[str]:
    """Every name in a text that CODE writes between quotes."""
    return {name for text in TEXT.findall(code) for name in NAME.findall(text)}


def without_comments(code: str) -> str:
    """CODE without its comments and without the lines that hold nothing else."""
    kept = NOT_CODE.sub(lambda found: "" if found[0].startswith("#") else found[0], code)
    return "\n".join(line.rstrip() for line in kept.split("\n") if line.strip())


def indent_of(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


class Definitions:
    """The definitions in the Elisa files FILES, a text for each path, by name. Their texts are
    cut out only when they are asked for: few of them are."""

    def __init__(self, files: dict[str, str]) -> None:
        self.places: dict[str, list[tuple[int, int]]] = {}
        self.paths = list(files)
        self.texts = list(files.values())
        self.lines: dict[int, list[str]] = {}
        for number, text in enumerate(self.texts):
            for match in DEFINITION.finditer(text):
                self.places.setdefault(match[2], []).append((number, match.start()))

    def names_under(self, source: str) -> set[str]:
        """The names that a file under the folder SOURCE defines."""
        return {name for name, places in self.places.items()
                if any(self.paths[number].startswith(source + "/") for number, _ in places)}

    def named(self, name: str) -> list[str]:
        """The text of every definition called NAME, however deeply it is nested: the headers it
        stands under, its attributes and its body. A `module` or `extend` that holds others is
        only a header, so naming it does not bring in all it holds."""
        return [self.cut(number, self.texts[number].count("\n", 0, start))
                for number, start in self.places.get(name, ())]

    def cut(self, number: int, start: int) -> str:
        """The definition at line START of the text NUMBER."""
        lines = self.lines.setdefault(number, self.texts[number].split("\n"))
        indent = indent_of(lines[start])
        end = start + 1
        while end < len(lines) and (not lines[end].strip() or indent_of(lines[end]) > indent):
            end += 1
        first = start
        while first and lines[first - 1].lstrip().startswith("@"):
            first -= 1
        return "\n".join(self.headers(lines, start, indent) + lines[first:end])

    @staticmethod
    def headers(lines: list[str], start: int, indent: int) -> list[str]:
        """The headers over line START, the outermost first."""
        found: list[str] = []
        for line in reversed(lines[:start]):
            if indent == 0:
                break
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            # `static else:` closes a `static if` but means nothing without its condition.
            condition = bool(found) and found[0].lstrip().startswith(("static else", "static elif"))
            if indent_of(line) < indent or condition and indent_of(line) == indent and line.lstrip().startswith("static "):
                indent = indent_of(line)
                found.insert(0, line)
        return found


def used_definitions(definitions: Definitions, roots: Iterable[str]) -> list[str]:
    """What DEFINITIONS has of ROOTS and of all that these use, directly or through each other.
    Names decide, so a definition that only shares its name with one in use is taken too: that
    costs misses, never a wrong object."""
    waiting = set(roots) & definitions.places.keys()
    used: dict[str, list[str]] = {}
    while waiting:
        name = waiting.pop()
        used[name] = definitions.named(name)
        for text in used[name]:
            waiting.update(other for other in names_in(text) if other in definitions.places and other not in used)
    return [text for name in sorted(used) for text in used[name]]


def program_files(root: str) -> dict[str, str]:
    """The Elisa files that the compiler in ROOT is made of, in order: PROGRAM and what it includes,
    directly or through other files. A file beside them, such as a new one of the standard library
    that the compiler does not use, is not among them."""
    waiting = [PROGRAM]
    files: dict[str, str] = {}
    while waiting:
        path = waiting.pop()
        if path in files:
            continue
        files[path] = read(root, path).decode()
        for name in INCLUDE.findall(files[path]):
            library = name.removeprefix("std:")
            waiting.append(os.path.join(STANDARD_LIBRARY, library) if library != name
                           else os.path.normpath(os.path.join(os.path.dirname(path), name)))
    return dict(sorted(files.items()))


def emitter_definitions(root: str) -> list[str]:
    """The definitions that decide what the emitter of the compiler in ROOT does."""
    files = {path: text for path, text in program_files(root).items() if path.startswith((*DEFINING_SOURCES, *NAMING_SOURCES))}
    definitions = Definitions({path: text for path, text in files.items() if path.startswith(DEFINING_SOURCES)})
    in_texts = set().union(*(names_in_texts(text) for path, text in files.items() if path.startswith(NAMING_SOURCES)))
    return used_definitions(definitions, in_texts & definitions.names_under(STANDARD_LIBRARY) | set(EMITTER_ROOTS))


def read(root: str, path: str) -> bytes:
    with open(os.path.join(root, path), "rb") as stream:
        return stream.read()


def emitter_recipe(snapshot: str) -> str:
    """`emitter <digest>`: the digest of SNAPSHOT's emitter and of its LLVM libraries."""
    digest = hashlib.sha256()
    for path in (path for source in EMITTER_FILES for path in files_under(snapshot, source)):
        digest.update(path.encode() + b"\0" + hashlib.sha256(read(snapshot, path)).digest())
    for text in emitter_definitions(snapshot):
        digest.update(hashlib.sha256(without_comments(text).encode()).digest())
    toolchain = json.loads(read(snapshot, "bin/elisac-stage1.provenance.json")).get("llvm_toolchain", {})
    digest.update("\0".join(recorded_file_digests(toolchain)).encode())
    return f"emitter {digest.hexdigest()}"


def recorded_file_digests(record) -> list[str]:
    """Every `sha256` a provenance record holds, in a fixed order."""
    if isinstance(record, dict):
        if isinstance(record.get("sha256"), str):
            return [record["sha256"]]
        return [value for key in sorted(record) for value in recorded_file_digests(record[key])]
    if isinstance(record, list):
        return [value for item in record for value in recorded_file_digests(item)]
    return []


def prune(folder: str, max_bytes: int, now: float | None = None) -> None:
    """Remove the least recently used objects until FOLDER holds at most MAX_BYTES of them, and
    staging files older than STALE_STAGING_SECONDS. A hit touches its entry, so use is mtime."""
    now = time.time() if now is None else now
    entries = []
    for name in os.listdir(folder):
        path = os.path.join(folder, name)
        try:
            status = os.stat(path)
        except FileNotFoundError:
            continue
        if name.endswith(".o"):
            entries.append((status.st_mtime, status.st_size, path))
        elif status.st_mtime < now - STALE_STAGING_SECONDS:
            os.unlink(path)
    total = sum(size for _, size, _ in entries)
    for _, size, path in sorted(entries):
        if total <= max_bytes:
            break
        os.unlink(path)
        total -= size


def main(argv: list[str]) -> int:
    if len(argv) == 3 and argv[1] == "recipe":
        print(emitter_recipe(argv[2]))
        return 0
    if len(argv) == 4 and argv[1] == "prune":
        prune(argv[2], int(argv[3]) << 20)
        return 0
    print("usage: stage1_part_cache.py recipe SNAPSHOT | prune FOLDER MAX_MB", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
