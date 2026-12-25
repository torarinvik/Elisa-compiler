#!/usr/bin/env python3
"""The rebuild's side of the partition object cache (docs/compiler/partition_object_cache.md).

    stage1_part_cache.py recipe SNAPSHOT       print the digest of the bootstrap compiler's emitter
    stage1_part_cache.py prune FOLDER MAX_MB   keep the most recently used objects, up to MAX_MB

The compiler puts its own settings into every partition's key. `recipe` adds what decides how
the bootstrap compiler in SNAPSHOT (a folder under build/stage1-rebuild) turns a partition's
bitcode into an object, its emitter: the passes Elisa adds to LLVM's, the set-up of the target
machine, the LLVM bridge and the LLVM libraries. The rest of the bootstrap, its code generator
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

# The emitter's own files, relative to a snapshot folder. The passes are written with the
# standard library, whose meaning is therefore part of theirs.
EMITTER_SOURCES = (
    "src/backend/llvm_passes", "src/backend/target_machine", "src/backend/llvm_c_api",
    "src/backend/llvm_c.elisa", "elisacore_std", "scripts/build_stage1_llvm_bridge.sh")
# Where the definitions stand that the emitter shares with the code generator.
SHARED_SOURCES = "src/backend"
DEFINITION = re.compile(
    r"( *)(?:(?:private|public|inline|ghost|static|mutable|packed|linear|const|global|extern) +)*"
    r"(?:def|struct|enum|variant|protocol|type|alias|module|const|global|extern) +"
    r"(?:mutable +)?([A-Za-z_][A-Za-z_0-9]*)")
NAME = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")
NOT_CODE = re.compile(r'"""(?:.|\n)*?"""|"(?:\\.|[^"\\\n])*"|#[^\n]*')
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


def definitions_in(code: str) -> list[tuple[str, str]]:
    """The name and text of every definition in CODE, however deeply it is nested: the headers
    it stands under, its attributes and its body. A `module` or `extend` that holds others is
    only a header, so naming it does not bring in all it holds."""
    lines = code.split("\n")
    indents = [len(line) - len(line.lstrip(" ")) if line.strip() else None for line in lines]
    found = []
    headers: list[tuple[int, str]] = []
    for start, line in enumerate(lines):
        indent = indents[start]
        if indent is None or line.lstrip().startswith("#"):
            continue
        # `static else:` closes a `static if` but means nothing without its condition.
        continued = line.lstrip().startswith(("static else", "static elif"))
        headers = [header for header in headers
                   if header[0] < indent or continued and header[0] == indent]
        match = DEFINITION.match(line)
        if match and not line.lstrip().startswith("module "):
            end = start + 1
            while end < len(lines) and (indents[end] is None or indents[end] > indent):
                end += 1
            first = start
            while first and lines[first - 1].lstrip().startswith("@"):
                first -= 1
            held = [text for _, text in headers] + lines[first:end]
            found.append((match[2], "\n".join(held)))
        if line.rstrip().endswith(":"):
            headers.append((indent, line))
    return found


def shared_definitions(emitter: Iterable[str], shared: Iterable[str]) -> list[str]:
    """The definitions in the SHARED texts that the EMITTER texts use, directly or through
    each other. Names decide, so a definition that only shares its name with one in use is
    taken too: that costs misses, never a wrong object."""
    by_name: dict[str, list[str]] = {}
    for code in shared:
        for name, text in definitions_in(code):
            by_name.setdefault(name, []).append(text)
    waiting = {name for code in emitter for name in names_in(code)} & by_name.keys()
    used: set[str] = set()
    while waiting:
        name = waiting.pop()
        used.add(name)
        for text in by_name[name]:
            waiting |= names_in(text) & by_name.keys() - used
    return [text for name in sorted(used) for text in by_name[name]]


def emitter_recipe(snapshot: str) -> str:
    """`emitter <digest>`: the digest of SNAPSHOT's emitter and of its LLVM libraries."""
    digest = hashlib.sha256()
    own = [path for source in EMITTER_SOURCES for path in files_under(snapshot, source)]
    texts: dict[str, bytes] = {}
    for path in own + files_under(snapshot, SHARED_SOURCES):
        with open(os.path.join(snapshot, path), "rb") as stream:
            texts[path] = stream.read()
    for path in own:
        digest.update(path.encode() + b"\0" + hashlib.sha256(texts[path]).digest())
    code = {path: text.decode() for path, text in texts.items() if path.endswith(".elisa")}
    emitter = [text for path, text in code.items() if path in own and path.startswith(SHARED_SOURCES)]
    shared = [text for path, text in code.items() if path not in own]
    for text in shared_definitions(emitter, shared):
        digest.update(hashlib.sha256(text.encode()).digest())
    with open(os.path.join(snapshot, "bin", "elisac-stage1.provenance.json")) as stream:
        toolchain = json.load(stream).get("llvm_toolchain", {})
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
