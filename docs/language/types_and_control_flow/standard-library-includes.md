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

Both compilers understand both prefixes. Stage1 reads its `elisacore_std` folder; Stage0, the
reference compiler written in Go, reads its own copy in `compiler/runtime/elisacore_std`. The
two copies are kept identical (`scripts/check_runtime_drift.sh`), so the same include names the
same source in either compiler, though the paths a compiler reports, as with `-emit deps`,
point into its own copy.

Checked by `test/parity/driver_and_tooling/intermediate_formats_and_projects/std_include_prefix_smoke.sh`.
