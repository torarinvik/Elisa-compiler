# Calling a shared library chosen at run time: `SharedLibraries`

`std:elisacore_dynamic_library.elisa` opens a shared library by path while the program
runs and takes the functions it exports as ordinary Elisa function values, of the type
the program names. A plug-in or other code picked at run time is then called like any
other function, with no host language in between.

```elisa
include "std:elisacore_runtime_prelude.elisa"
include "std:elisacore_dynamic_library.elisa"

def doubled_by_plugin(path: cstr, value: i64) -> i64 error[LibraryError] can[SharedLibrary.Load, Unsafe.PointerCast]:
    library: SharedLibraryHandle = try SharedLibraries::open(path)
    double: fn(i64) -> i64 = try SharedLibraries::function[fn(i64) -> i64](library, "double")
    double(value)
```

- `SharedLibraries::open(path)` raises `LibraryError.NotOpened` when there is no such
  file or it is not a library for this machine. Every symbol is resolved when the library
  opens, so a missing dependency fails here and not at a later call.
- `SharedLibraries::address(library, name)` gives a symbol's address and
  `SharedLibraries::function[F](library, name)` the same address as a value of the
  function type `F`. Both raise `LibraryError.MissingSymbol` when the library exports no
  such name.
- `SharedLibraries::close(library)` gives the library back and returns false when the
  system refused. A function taken from the library must not be called afterwards.

Nothing checks that the library defines the function with the type the program names:
as in C, a mismatch is undefined behaviour, which is why `function` needs
`Unsafe.PointerCast`. Opening a library runs its initialisers and brings new code into
the process: the effect `SharedLibrary.Load`, which callers see. The module exists on
macOS, Linux and FreeBSD (`dlopen`) and on Windows (`LoadLibraryA`); a WebAssembly
target has no definition of it.
