#!/usr/bin/env python3
"""The rebuild's side of the partition object cache (docs/compiler/partition_object_cache.md).

    stage1_part_cache.py recipe SNAPSHOT       print the digest of the bootstrap compiler's emitter
    stage1_part_cache.py prune FOLDER MAX_MB   keep the most recently used objects, up to MAX_MB

The compiler puts its own settings into every partition's key. `recipe` adds what decides how
the bootstrap compiler in SNAPSHOT (a folder under build/stage1-rebuild) turns a partition's
bitcode into an object: its backend and standard library sources, the script that builds its
LLVM bridge, and the LLVM libraries it links. The rest of the bootstrap only decides the
bitcode, which the key holds already, so an edit outside the backend keeps the cache.
"""
from __future__ import annotations

import hashlib
import json
import os
import sys
import time

# What decides what a bootstrap compiler does with a partition's bitcode, relative to its
# snapshot folder.
EMITTER_SOURCES = ("src/backend", "elisacore_std", "scripts/build_stage1_llvm_bridge.sh")
# A cache entry is `<key>.o`; anything else is a staging file, which a build that was killed
# can leave behind. One this old belongs to no running build.
STALE_STAGING_SECONDS = 3600


def emitter_recipe(snapshot: str) -> str:
    """`emitter <digest>`: the digest of SNAPSHOT's emitter sources and LLVM libraries."""
    digest = hashlib.sha256()
    for source in EMITTER_SOURCES:
        start = os.path.join(snapshot, source)
        paths = [start] if os.path.isfile(start) else sorted(
            os.path.join(folder, name) for folder, _, names in os.walk(start) for name in names)
        for path in paths:
            digest.update(os.path.relpath(path, snapshot).encode() + b"\0")
            with open(path, "rb") as stream:
                digest.update(hashlib.sha256(stream.read()).digest())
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
