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

## Infinities and numbers that are none

`std:elisacore_float_kinds.elisa` holds the infinities and tells what a floating-point number is,
for `f64` and `f32`:

```elisa
include "std:elisacore_float_kinds.elisa"

def least(losses: view[f64]) -> f64:
    for loss in losses |best: f64 = Floats::INFINITY| -> best:
        best <- loss if Floats::is_finite(loss) and loss < best
```

The constants are `INFINITY`, `NEGATIVE_INFINITY`, `INFINITY_F32` and `NEGATIVE_INFINITY_F32`; the
functions are `is_finite` and `is_nan`. The functions read the bits of the number, so their answers
stay right under `-ffast-math`, which drops a comparison such as `value != value`. They call no
library function and work the same in a WebAssembly module.

Checked by `test/parity/runtime_library/numbers/float_kinds_smoke.sh`.

## Including a library installed elsewhere

A library of Elisa sources that is installed apart from the program, such as a package's
source folder, is named by an include directory. `elisac-stage1 -I DIR` may be given more than
once. A relative include that cannot be read beside the file that writes it is looked for in
each directory, in the order given, and the first readable file wins. The file beside the
includer always comes first, so an include directory never changes what an include that already
resolves means. A relative `DIR` is taken from the working directory of the command. A project
manifest's `includeDirs` field follows the same rule in both compilers.

```sh
elisac-stage1 -I "$LIBRARY_SOURCES" -o program.o program.elisa
```

```elisa
include "estimation/linear.elisa"
```

Checked by `test/parity/driver_and_tooling/whole_program_oracles/cli_includes_smoke.sh`.
