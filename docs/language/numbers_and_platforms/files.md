# Paths and stable storage

Every path is UTF-8 on every system. On Windows `fopen`, `unlink` and the modules below
convert it to UTF-16 for the system's wide calls, so a name may hold any letter. Bytes that
are not UTF-8 are read in the system's code page, as the C runtime's own narrow calls read
them. Offsets of `fseek` and `ftell` have 64 bits everywhere.

## Whole files

`WholeFiles`, from `std:whole_files.elisa`, writes a file so that a reader, or a restart after a
power cut, finds either what stood there before or all of the new content:

```elisa
include "std:elisacore_runtime_prelude.elisa"
include "std:whole_files.elisa"

# Counts one more start of the program in the file `starts`, which holds a letter for each.
def started() -> void error[WholeFileError] can[Blocking.IO, Memory{Allocate,Release}, Abort.Panic]:
    starts: mutable darray[u8] = catch WholeFiles::read("starts", 1000):
        starts: starts
        error reason: [] if reason == WholeFileError.Missing else raise reason
    starts <- starts.push(120)
    try WholeFiles::replaced("starts", starts[:])
```

- `replaced(path, content, mode)` puts the content in place of any earlier file. Without a mode
  the file keeps the permissions of the earlier one; a new file is for its owner alone (384).
  Where the path is a symbolic link, the file that it leads to is replaced and the link stays; a
  link that leads nowhere is refused. So are directories, devices and pipes.
- `replaced_unconfirmed(path, content, mode)` does the same without waiting for the drive, which
  takes most of the time for a small file. Running programs find the old content or all of the
  new one, but a power cut may damage the file. It is for files that can be made again, such as
  those of a cache.
- `created(path, content, mode)` writes a file only where nothing has its name, not even a link,
  and raises `Taken` otherwise. Of several programs that create the same file one does. It needs
  a file system with hard links.
- `read(path, most)` gives all that a file holds, and raises `TooLong` where that is more than
  `most` bytes. It counts what it reads, so a file that grows meanwhile, or a device without an
  end, cannot fill the memory.

A path is text without a zero at its end; an empty one, or one with a zero inside, raises `Path`.
`Unwritten` says that everything is as it was. `Uncertain` says that **the new content is in
place**, but the system did not confirm that the drive has its name, so a power cut may still
bring back what stood there before.

The content is first written to a new file beside its place, whose name is seven characters
longer, and which is removed where anything fails. The new file belongs to the user who runs the
program. On Windows a link itself is replaced, of the permissions only whether the owner may
write is kept, and a file that nobody may write is not replaced.

## The steps by themselves

`PosixFile`, from `std:posix_file.elisa`, has the calls that `WholeFiles` is made of, for programs
that write a file piece by piece:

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

The tests run on macOS and Linux. For FreeBSD and Windows they only compile the code, so what is
said here of Windows was not tried there.
