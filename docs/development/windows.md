# Building and using Elisa on Windows

The Stage1 compiler runs natively on Windows. It is tested on arm64; x86-64 uses the same
code with the x86-64 toolchain. It uses the MinGW
toolchain from MSYS2: Clang, lld and LLVM, linked against the Universal C Runtime. Compiled
programs are ordinary PE executables that need no MSYS2 DLLs.

## Install the toolchain

1. Install [MSYS2](https://www.msys2.org/).
2. Open the **MSYS2 CLANGARM64** shell on an arm64 machine, or **MSYS2 CLANG64** on x86-64.
   Every command below runs in that shell.
3. Install the toolchain. Use the `mingw-w64-clang-x86_64-` prefix in a CLANG64 shell:

   ```sh
   pacman -S --needed git make python mingw-w64-clang-aarch64-clang \
     mingw-w64-clang-aarch64-lld mingw-w64-clang-aarch64-llvm mingw-w64-clang-aarch64-z3
   ```

The scripts read the machine's real architecture from `llvm-config`, so an arm64 machine is
detected as arm64 even though MSYS2's `uname -m` reports x86-64 there.

## Get a Stage1 compiler

Stage1 compiles itself for Windows on another machine, and the Windows machine links the
result. Compiling the whole compiler needs more memory than a small virtual machine has,
so this is the recommended route.

On macOS or Linux, with a seeded Stage1 (see the [README](../../README.md)), compile the
compiler and its runtime for Windows. Use `x86_64-w64-windows-gnu` for an x86-64 machine:

```sh
scripts/elisac_stage1.sh -target-triple aarch64-w64-windows-gnu -emit obj -O2 \
  -o elisac-stage1-windows.o src/driver/elisac.elisa
ELISA_STAGE1_RUNTIME_STD=1 ELISACORE_FORCE_CONTRACTS=1 scripts/elisac_stage1.sh \
  -target-triple aarch64-w64-windows-gnu -emit obj -O2 \
  -o runtime-windows.o elisacore_std/elisacore_runtime.elisa
```

Copy both objects to a checkout of the same commit on Windows, then link there:

```sh
scripts/link_windows_stage1.sh elisac-stage1-windows.o runtime-windows.o
```

This writes `bin/elisac-stage1.exe` and `build/runtime/elisacore_runtime.o`.

## Compile and run

The compiler finds its standard library and runtime object from its own location, so it runs
from any directory. Outside the MSYS2 shell, in `cmd.exe` or PowerShell, put the toolchain's
`bin` directory on `PATH` first, for example `C:\msys64\clangarm64\bin`: the compiler loads
LLVM's DLLs from there and links programs with its `clang`.

```sh
bin/elisac-stage1.exe -emit exe -o hello.exe examples/hello.elisa
./hello.exe
bin/elisac-stage1.exe -emit test my_tests.elisa
```

Paths may use `\` or `/`, and drive-absolute paths such as `C:\work\main.elisa` work.

`-emit pymodule-so` builds a Python extension as a DLL, named with a suffix Python loads
there, such as `.pyd`. Set `PYTHON_BIN` to a Windows CPython: the extension links against
that interpreter's import library, `libs\pythonXY.lib` under its base prefix.

```sh
PYTHON_BIN=C:/Python313/python.exe bin/elisac-stage1.exe -emit pymodule-so -o demo.pyd demo.elisa
```

## Differences from macOS and Linux

- A panic prints its message but no stack trace.
- Parallel code generation (`ELISA_STAGE1_EMIT_JOBS`) is unavailable, because Windows has no
  `fork`; compiles run as a single job.
- Text that LLVM writes, such as `-emit llvm` output, uses CRLF line endings, as Clang's does
  on Windows.
- The wrapper script `scripts/elisac_stage1.sh` checks that the compiler matches its sources.
  A compiler linked with `link_windows_stage1.sh` has no seed record, so set
  `ELISA_ALLOW_STALE_STAGE1=1` to use the wrapper with it, or run `bin/elisac-stage1.exe`
  directly.
