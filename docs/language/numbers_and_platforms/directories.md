# Reading the entries of a directory: `Directories`

`std:elisacore_directories.elisa` reads the names in a directory while the program runs, to
find the plug-ins, data files or other inputs placed there.

```elisa
include "std:elisacore_runtime_prelude.elisa"
include "std:elisacore_directories.elisa"

# How many entries `directory` has left whose names end in `suffix`.
def counted(directory: Directory&, suffix: sview) -> i64 can[Blocking.IO, Unsafe.PointerCast]:
    while true |total: mutable i64 = 0| -> total:
        name: sview = get Directories::next(directory) else break
        total <- total + (1 if name.len >= suffix.len and name[name.len - suffix.len:] == suffix else 0)
```

- `Directories::open(path)` raises `DirectoryError.NotOpened` when there is no such
  directory, the path is not a directory, or the program may not read it.
- `Directories::next(directory)` gives the next entry's name, or null once every entry has
  been read. `.` and `..` are left out, and the order is the file system's, so sort the
  names when the order matters. The name is a view into the directory's own buffer and is
  valid only until the next read or the close: copy it to keep it.
- `Directories::close(directory)` gives the directory back and returns false when the
  system refused.

The module exists on macOS, Linux and FreeBSD (`opendir` and `readdir`) and on Windows
(`FindFirstFileW`). WebAssembly targets have no definition of it yet.

A directory cannot yet be walked with `for name in directory:`: the iteration protocols grant
no effects to their methods, and reading a directory blocks on the file system.
