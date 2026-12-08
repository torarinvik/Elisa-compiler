import hashlib, os, sys
h = hashlib.sha256()
h.update(b"elisa-parity-tree-content-v2\0")
root = sys.argv[1]
bases = [os.path.join(root, top) for top in ("test", "scripts", "elisacore_std", "src", "tools")]
probe = os.path.join(root, ".probe")
if os.path.lexists(probe):
    bases.append(probe)
core = os.path.abspath(os.environ.get("ELISA_CORE") or os.path.join(root, "../../Go projects/Elisa-core"))
bases.extend(os.path.join(core, "compiler", top) for top in ("src", "test", "vendor"))
bases.append(os.path.join(core, "compiler/runtime/elisacore_std"))

# A committed symlink (tools/linux_shim/cc -> clang) is a tree input like a file: it is
# hashed by its target text when it resolves to a regular file inside the hashed tree, whose
# content the walk hashes anyway. A link leaving the tree cannot be fingerprinted.
def link_inside(path, real_bases):
    target = os.path.realpath(path)
    return os.path.isfile(target) and any(
        target == base or target.startswith(base + os.sep) for base in real_bases)
real_bases = [os.path.realpath(base) for base in bases]
for base in bases:
    if not os.path.lexists(base):
        # A folder this checkout does not have, such as an Elisa-core without vendor/,
        # is an input like any other: hash its absence instead of refusing the cache.
        h.update(base.encode()); h.update(b"\0absent\0")
        continue
    if os.path.islink(base) or not os.path.isdir(base):
        raise SystemExit(1)
    h.update(base.encode()); h.update(b"\0dir\0")
    h.update(str(os.stat(base).st_mode & 0o7777).encode()); h.update(b"\0")
    def fail_walk(error):
        raise error
    for dirpath, dirnames, filenames in os.walk(base, onerror=fail_walk):
        dirnames[:] = sorted(d for d in dirnames if base == probe or not d.startswith("."))
        for name in dirnames:
            path = os.path.join(dirpath, name)
            if os.path.islink(path):
                raise SystemExit(1)
            try:
                mode = os.stat(path).st_mode & 0o7777
            except OSError:
                raise SystemExit(1)
            h.update(path.encode()); h.update(b"\0dir\0")
            h.update(str(mode).encode()); h.update(b"\0")
        for name in sorted(filenames):
            fp = os.path.join(dirpath, name)
            if os.path.islink(fp):
                if not link_inside(fp, real_bases):
                    raise SystemExit(1)
                h.update(fp.encode()); h.update(b"\0link\0")
                h.update(os.readlink(fp).encode("utf-8", "surrogateescape")); h.update(b"\0")
                continue
            try:
                if not os.path.isfile(fp):
                    raise OSError("non-regular parity cache input")
                digest = hashlib.sha256()
                with open(fp, "rb") as source:
                    for chunk in iter(lambda: source.read(1 << 20), b""):
                        digest.update(chunk)
            except OSError:
                raise SystemExit(1)
            h.update(fp.encode()); h.update(b"\0file\0")
            h.update(str(os.stat(fp).st_mode & 0o7777).encode()); h.update(b"\0")
            h.update(digest.digest())
for name in ("go.mod", "go.sum"):
    fp = os.path.join(core, "compiler", name)
    try:
        if os.path.islink(fp) or not os.path.isfile(fp):
            raise OSError("non-regular parity cache input")
        digest = hashlib.sha256()
        with open(fp, "rb") as source:
            for chunk in iter(lambda: source.read(1 << 20), b""):
                digest.update(chunk)
    except OSError:
        raise SystemExit(1)
    h.update(fp.encode()); h.update(b"\0file\0")
    h.update(str(os.stat(fp).st_mode & 0o7777).encode()); h.update(b"\0")
    h.update(digest.digest())
print(h.hexdigest())
