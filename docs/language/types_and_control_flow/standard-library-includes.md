# Including the standard library

An `include` names another source file whose declarations become part of the program. A
plain path is read relative to the file that writes the `include`:

```elisa
include "helpers/geometry.elisa"
```

The standard library ships with the compiler, so its place on disk depends on where the
compiler is installed. Rather than spelling that path, a program names a standard library
file with a prefix. `std:` and `@std/` are two spellings of the same prefix:

```elisa
include "std:collections.elisa"
include "@std/elisacore_math.elisa"
```

Either one reads the file from the `elisacore_std` folder of the compiler that is running.
`ELISA_STAGE1_ROOT`, when set, names that installation instead. A standard library file that
does not exist is an error, like any other include that cannot be read. A relative path can
never start with `@`, so the `@std/` spelling cannot change what an existing include means.

Stage1 understands both prefixes. Stage0, the reference compiler written in Go, reads only
plain paths, so a program that both compilers build includes the standard library by its
relative path, as the programs under `test/differential/` do.

Checked by `test/parity/driver_and_tooling/intermediate_formats_and_projects/std_include_prefix_smoke.sh`.
