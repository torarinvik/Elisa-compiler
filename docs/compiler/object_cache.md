# Object cache

After an edit to a file that many programs include, a build compiles each of those programs
again, and many of them come out as they were: they include the file but do not use the changed
function. The object cache keeps such a program from being optimised and turned into machine code
again. The code is in [`object_cache.elisa`](../../src/driver/host/object_cache.elisa).

## How a compilation uses it

With `ELISA_STAGE1_OBJECT_CACHE_DIR` naming a folder, a compilation at `-O1` or above that makes
an object (`-emit obj`, `-emit exe`, `-emit pymodule-so`):

1. reads, checks and lowers the whole program as always, with the same messages;
2. removes the functions and globals that nothing in the program reaches, and computes the digest of
   what is left of the LLVM module, before any other pass;
3. writes the object from the folder where one with that digest is there, and otherwise makes it
   and keeps it.

The check still decides whether there is an output. Programs and Python modules are linked each
time. For a Python module the folder also keeps the object of the C code between Python and the
module, which clang makes. Its digest covers that code after the preprocessor, and so all that
Python's headers and the system's say, with clang's version and the flags. Link-time optimisation, text and bitcode do not use the cache.

A build tool that puts the folder beside its other products removes it with them. Removing it only
costs time.

## What the digest covers

The digest is the SHA-256 of

- **the module's bitcode**, with use-list order. Whatever the lowering read anywhere in the
  program is in it: bodies of functions, layouts, constants, facts about the whole program, line
  numbers in messages, debug information and the path of the source. So there is no list of the
  files or the facts that an object depends on, which could be incomplete;
- **the settings**: all variables of the environment whose names begin with `ELISA`, where the
  options of the command line are too, except those that say where something is read or written;
- **the target**: triple, processor and features, and the version of LLVM;
- **the compiler**: the path of its file and of the one that holds LLVM, with the place on the
  disk, the size and the time of writing of each.

A variable that is new and that this list does not know counts, so that at worst an object is made
once more.

So a name in the module must not tell where in the whole program something stands, or an edit of one
file would change the modules of all programs that include it. The copy of a helper that is made for
a handler, for example, is named after the helper's line in its own file.

## The folder

For each source, target and setting the folder holds the last four objects, so that an edit and its
taking back both find theirs. Each file begins with the digest and a checksum of the object. Files
are written beside their place and then renamed. One that was cut short or damaged counts as absent.

## Comparing

`ELISA_STAGE1_OBJECT_CACHE_CHECK=1` makes each object in any case and refuses the compilation, with
an error, where the folder holds another one for the same digest. `ELISA_STAGE1_TIMINGS=1` prints
`stage1-object-cache: hit` or `miss`, and the time of the digest as the phase `object-cache`.

The smoke test
[`object_cache_smoke.sh`](../../test/parity/driver_and_tooling/emit_parity/object_cache_smoke.sh)
compares objects with and without the cache after edits and changed settings.

The [partition object cache](partition_object_cache.md) is another one: it holds parts of one large
module, which the partitioned rebuild of the compiler itself optimises and emits one by one.
