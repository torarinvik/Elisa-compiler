"""Stable file identities and hashes for Stage1 provenance."""
import hashlib
import json
import os
from pathlib import Path


def file_stat_identity(path):
    stat = Path(path).stat()
    return {
        "size": stat.st_size,
        "mtime_ns": stat.st_mtime_ns,
        "ctime_ns": stat.st_ctime_ns,
        "device": stat.st_dev,
        "inode": stat.st_ino,
    }

def valid_sha256(value):
    return (
        isinstance(value, str)
        and len(value) == 64
        and all(character in "0123456789abcdef" for character in value)
    )

def sha256_file(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def fingerprint_artifact(path, previous=None, exact=False, description="artifact"):
    path = Path(path).resolve()
    try:
        identity = file_stat_identity(path)
    except OSError as error:
        raise RuntimeError(f"could not stat {description} {path}: {error}") from error
    previous = previous if isinstance(previous, dict) else {}
    prior_digest = previous.get("sha256")
    reusable = (
        not exact
        and all(previous.get(key) == value for key, value in identity.items())
        and valid_sha256(prior_digest)
    )
    if reusable:
        digest = prior_digest
    else:
        digest = sha256_file(path)
        try:
            after_identity = file_stat_identity(path)
        except OSError as error:
            raise RuntimeError(f"could not restat {description} {path}: {error}") from error
        if after_identity != identity:
            raise RuntimeError(f"{description} changed while fingerprinting: {path}")
    return {"path": str(path), **identity, "sha256": digest}


def file_inventory(root, paths):
    files = set()
    for path in paths:
        if not path.is_dir():
            if path.is_file():
                files.add(str(path))
            continue
        directories = [path]
        while directories:
            with os.scandir(directories.pop()) as entries:
                for entry in entries:
                    if entry.is_dir(follow_symlinks=False):
                        directories.append(entry.path)
                    elif entry.is_file():
                        files.add(entry.path)
    inventory = []
    prefix = str(root).rstrip(os.sep) + os.sep
    for name in files:
        path = Path(name)
        relative = name[len(prefix):] if name.startswith(prefix) else path.relative_to(root).as_posix()
        inventory.append((relative.replace(os.sep, "/"), path))
    return sorted(inventory)


def digest_files(inventory):
    digest = hashlib.sha256()
    for relative, path in inventory:
        digest.update(relative.encode("utf-8"))
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def stat_inventory_digest(inventory, freshness_extensions=(), *, writes_only=False):
    digest = None if writes_only else hashlib.sha256()
    # Without ctime: macOS bumps ctime when it attaches com.apple.macl/provenance
    # attributes to a file about a second after an editor saves it, which says
    # nothing about the bytes a build read. mtime, size and inode still change on
    # every write, including a write that is reverted during the build.
    write_digest = hashlib.sha256()
    newest_source_mtime_ns = None
    newest_source_path = None
    for relative, path in inventory:
        stat = path.stat()
        name = relative.encode("utf-8") + b"\0"
        # These are the existing canonical JSON fields in sorted order.
        # All values are integers, so formatting them avoids two dicts and
        # two general-purpose JSON encodes for every file.
        fields = (
            f'"device":{stat.st_dev},"inode":{stat.st_ino},'
            f'"mtime_ns":{stat.st_mtime_ns},"size":{stat.st_size}}}\0'
        )
        if digest is not None:
            digest.update(name)
            digest.update((f'{{"ctime_ns":{stat.st_ctime_ns},' + fields).encode("ascii"))
        write_digest.update(name)
        write_digest.update(("{" + fields).encode("ascii"))
        # Preserve the former `find ... -newer BIN` freshness rule while collecting it
        # during this inventory pass. `find -type f` does not follow file symlinks.
        if freshness_extensions and path.suffix in freshness_extensions:
            mtime_ns = stat.st_mtime_ns
            if (newest_source_mtime_ns is None or mtime_ns > newest_source_mtime_ns) and not path.is_symlink():
                newest_source_mtime_ns = mtime_ns
                newest_source_path = relative
    return digest.hexdigest() if digest is not None else None, write_digest.hexdigest(), newest_source_mtime_ns, newest_source_path


def recorded_stage0_revision(compiler):
    """The Stage0 commit behind a compiler, read from the build record beside it, or None.

    A Stage0 record names its own commit; a Stage1 record names the Stage0 commit
    that seeded it.
    """
    if not compiler:
        return None
    try:
        record = json.loads(Path(f"{Path(compiler).expanduser().resolve()}.provenance.json").read_text())
    except (OSError, ValueError):
        return None
    if not isinstance(record, dict):
        return None
    revision = record.get("stage0_source_revision", record.get("source_revision"))
    return revision if isinstance(revision, dict) else None
