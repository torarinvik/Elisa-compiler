"""Where the Stage0 cache lives, what the standard library contributes to its key, and how
the store stays within its size limit.

The store is build/cache/stage0_oracle/ in the checkout that owns this tools/ folder. Every
key already names that checkout, so a store shared between checkouts could never be hit
across them; it only grew. ELISA_S0_CACHE_DIR still relocates it.

The size limit is ELISA_S0_CACHE_MAX_MB (default 4096). A hit marks its entry as recently
used; after a store, at most once a minute, the least recently used entries are removed until
the store is back under three quarters of the limit.
"""
import hashlib
import os
import shutil
import stat
import tempfile
import time

DEFAULT_LIMIT_MEGABYTES = 4096
SWEEP_INTERVAL_SECONDS = 60
SWEEP_TARGET_FRACTION = 0.75
SWEEP_MARKER = "last-sweep"


def default_cache_root():
    tools_folder = os.path.dirname(os.path.abspath(__file__))
    return os.path.join(os.path.dirname(tools_folder), "build", "cache", "stage0_oracle")


def limit_bytes():
    text = os.environ.get("ELISA_S0_CACHE_MAX_MB", "").strip()
    megabytes = int(text) if text.isdigit() and int(text) > 0 else DEFAULT_LIMIT_MEGABYTES
    return megabytes << 20


def _elisacore_module_root(start):
    """The nearest folder at or above `start` whose go.mod declares `module elisacore`."""
    folder = os.path.abspath(start)
    while True:
        try:
            with open(os.path.join(folder, "go.mod"), "rb") as module_file:
                if module_file.read(4096).strip().startswith(b"module elisacore"):
                    return folder
        except OSError:
            pass
        parent = os.path.dirname(folder)
        if parent == folder:
            return None
        folder = parent


def standard_library_folders(real_compiler):
    """Every elisacore_std folder Stage0 may pick: Stage0 searches from its own source folder,
    the working directory and its executable's folder, so the key covers each candidate that
    exists. The source folder is compiled into the binary; for a binary built in its own
    checkout it is the executable's module, which is the last candidate here."""
    folders = []
    for start in (os.getcwd(), os.path.dirname(os.path.realpath(real_compiler))):
        module_root = _elisacore_module_root(start)
        if module_root is None:
            continue
        candidate = os.path.realpath(os.path.join(module_root, "runtime", "elisacore_std"))
        if os.path.isdir(candidate) and candidate not in folders:
            folders.append(candidate)
    return folders


def _folder_files(folder):
    for current, directories, files in os.walk(folder):
        directories.sort()
        for name in sorted(files):
            yield os.path.join(current, name)


def standard_library_digest(real_compiler, root):
    """SHA-256 over the path, size and bytes of every file in each candidate std folder.

    The digest is remembered under a signature of every file's inode, size, mtime and ctime,
    so an unchanged folder costs one stat per file instead of a full read."""
    signature, files = hashlib.sha256(), []
    for folder in standard_library_folders(real_compiler):
        signature.update(b"folder\0" + folder.encode() + b"\0")
        for path in _folder_files(folder):
            info = os.lstat(path)
            if not stat.S_ISREG(info.st_mode):
                raise OSError("standard library entry is not a regular file: " + path)
            signature.update(("%s|%d|%d|%d|%d\0" % (path, info.st_ino, info.st_size,
                                                   info.st_mtime_ns, info.st_ctime_ns)).encode())
            files.append(path)
    memo = os.path.join(root, "std." + signature.hexdigest()[:32])
    try:
        with open(memo, "rb") as memo_file:
            remembered = memo_file.read(65).decode("ascii").strip()
        if len(remembered) == 64:
            return remembered
    except (OSError, UnicodeDecodeError):
        pass
    content = hashlib.sha256()
    for path in files:
        with open(path, "rb") as source:
            data = source.read()
        content.update(path.encode() + b"\0" + str(len(data)).encode() + b"\0" + data)
    digest = content.hexdigest()
    os.makedirs(root, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=root, prefix="std-hash.", delete=False) as memo_file:
        memo_file.write(digest)
    os.replace(memo_file.name, memo)
    return digest


def mark_used(entry):
    """Record a hit, so eviction removes the entries unused for longest first."""
    try:
        os.utime(entry)
    except OSError:
        pass


def _entry_size(entry):
    total = 0
    with os.scandir(entry) as files:
        for item in files:
            total += item.stat(follow_symlinks=False).st_size
    return total


def sweep_if_due(root):
    """Evict least recently used entries when the store exceeds its limit."""
    marker = os.path.join(root, SWEEP_MARKER)
    now = time.time()
    try:
        if now - os.stat(marker).st_mtime < SWEEP_INTERVAL_SECONDS:
            return
    except FileNotFoundError:
        pass
    except OSError:
        return
    try:
        with open(marker, "w"):
            pass
        entries = []
        with os.scandir(root) as shards:
            for shard in shards:
                if len(shard.name) != 2 or not shard.is_dir(follow_symlinks=False):
                    continue
                with os.scandir(shard.path) as items:
                    for item in items:
                        if (item.name.startswith("w.") or ".evicted." in item.name
                                or not item.is_dir(follow_symlinks=False)):
                            continue
                        entries.append((item.stat(follow_symlinks=False).st_mtime,
                                        _entry_size(item.path), item.path))
    except OSError:
        return
    total = sum(size for _, size, _ in entries)
    if total <= limit_bytes():
        return
    target = int(limit_bytes() * SWEEP_TARGET_FRACTION)
    for _, size, path in sorted(entries):
        if total <= target:
            break
        # Rename first: a reader then sees the entry whole or not at all.
        doomed = path + ".evicted.%d" % os.getpid()
        try:
            os.rename(path, doomed)
        except OSError:
            continue
        shutil.rmtree(doomed, ignore_errors=True)
        total -= size


def publish_entry(entry, root, files, sources_unchanged):
    """Write FILES (name -> bytes, None to leave out) as the cache entry ENTRY, atomically.
    `rc` is written last. Nothing is published when SOURCES_UNCHANGED() is false by then, the
    entry or its shard is a symlink, or a concurrent writer published it first."""
    tmp = None
    try:
        shard = os.path.dirname(entry)
        if os.path.islink(shard) or os.path.islink(entry):
            raise OSError("symlinked cache shard or entry")
        os.makedirs(shard, exist_ok=True)
        if os.path.islink(shard) or os.path.islink(entry):
            raise OSError("symlinked cache shard or entry")
        tmp = tempfile.mkdtemp(prefix="w.", dir=shard)
        for name, data in files.items():
            if data is not None and name != "rc":
                with open(os.path.join(tmp, name), "wb") as f:
                    f.write(data)
        with open(os.path.join(tmp, "rc"), "wb") as f:
            f.write(files["rc"])
        try:
            if not sources_unchanged():
                raise OSError("source/include changed before cache publication")
            os.rename(tmp, entry)
            tmp = None
            sweep_if_due(root)
        except OSError:
            pass  # a concurrent writer won
    except OSError:
        pass
    finally:
        if tmp is not None:
            shutil.rmtree(tmp, ignore_errors=True)
