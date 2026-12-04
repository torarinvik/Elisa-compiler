"""The deadline of a Stage1 compile run with an incremental cache: warm or cold.

A compile counts as warm when an earlier compile with the same cache folder succeeded with
the same Stage1 product, the same driver script and the same runtime object. That compile
left its records in the cache, so this one may take five seconds. Any other compile starts
cold: the cache is empty, was made by another product, or a seed replaced the compiler. A cold
compile analyses every function and runs under a 300-second guard against hangs instead.

The record of the last successful compile is the file `warm.stamp` in the cache folder.
"""
import hashlib
import os
import sys
from pathlib import Path

WARM_SECONDS = 5
COLD_SECONDS = 300
STAMP_NAME = "warm.stamp"
REPOSITORY = Path(__file__).resolve().parents[3]


def product_identity(command):
    """A digest of the executable files the command runs, plus the Stage1 product and runtime."""
    candidates = [Path(argument) for argument in command]
    candidates += [REPOSITORY / "bin" / "elisac-stage1", REPOSITORY / "build" / "runtime" / "elisacore_runtime.o"]
    digest = hashlib.sha256()
    for candidate in candidates:
        if candidate.is_file() and (os.access(candidate, os.X_OK) or candidate.suffix in (".sh", ".o")):
            digest.update(str(candidate.resolve()).encode())
            digest.update(hashlib.sha256(candidate.read_bytes()).digest())
    return digest.hexdigest()


def stage1_deadline(cache, command):
    """Set the cache for the compile and return its deadline in seconds."""
    cache.mkdir(parents=True, exist_ok=True)
    os.environ["ELISA_STAGE1_INCREMENTAL_CACHE_DIR"] = str(cache)
    stamp = cache / STAMP_NAME
    if stamp.is_file() and stamp.read_text(encoding="utf-8").strip() == product_identity(command):
        return WARM_SECONDS
    print(f"stage1 compile: cold incremental cache in {cache}: the {COLD_SECONDS}-second guard "
          f"applies instead of the {WARM_SECONDS}-second limit", file=sys.stderr)
    return COLD_SECONDS


def record_warm_cache(cache, command):
    """Remember that this product compiled successfully with this cache."""
    (cache / STAMP_NAME).write_text(product_identity(command) + "\n", encoding="utf-8")
