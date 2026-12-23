# Paths and stable storage

Every path is UTF-8 on every system. On Windows `fopen`, `unlink` and the modules below
convert it to UTF-16 for the system's wide calls, so a name may hold any letter. Bytes that
are not UTF-8 are read in the system's code page, as the C runtime's own narrow calls read
them. Offsets of `fseek` and `ftell` have 64 bits everywhere.

`PosixFile`, from `std:posix_file.elisa`, replaces a file so that a reader, or a restart after
a failure, finds either the earlier file or the new one, whole:

```elisa
include "std:posix_file.elisa"

def saved(bytes: view[u8], path: cstr) -> bool can[Blocking.IO, Memory{Allocate,Release}, Abort.Panic, Unsafe.PointerCast]:
    name: mutable darray[u8] = PosixFile::temporary_name(path)
    stream: mutable heap void& = get PosixFile::create_temporary(name[:]) else return false
    stored = fwrite((&bytes[0]).cast[void&], 1, bytes.len, stream) == bytes.len and PosixFile::synchronize(stream)
    fclose(stream) == 0 and stored and PosixFile::replace((&name[0]).cast[cstr], path) and PosixFile::synchronize_parent(path)
```

- `synchronize(stream)` returns once the file's contents are on the drive: `fsync`, with
  `F_FULLFSYNC` on macOS, and `FlushFileBuffers` on Windows.
- `replace(source, destination)` gives `source` the name `destination`, whose earlier file
  goes, in one step. Windows refuses this while another program holds either file, as a
  virus scanner does for a moment, so there it tries for a second.
- `synchronize_parent(path)` brings the new name to the drive. On Windows `replace` has done
  so already.
- `lock_shared` and `lock_exclusive` take advisory locks. They stop only programs that ask
  for the lock too. `try_lock_shared` and `try_lock_exclusive` do not wait: they answer false
  where another holds a lock in the way.
- `set_mode(path, mode)` sets who may read, write and run a file, in the numbers of POSIX.
  Windows keeps of these only whether the owner may write.
- `withhold(stream)` keeps an open file from programs that this one starts later, and
  `descriptor(stream)` is the number by which one of them can be given it
  ([child processes](child-processes.md)).

The tests run on macOS and Linux. For FreeBSD and Windows they only compile the code.
