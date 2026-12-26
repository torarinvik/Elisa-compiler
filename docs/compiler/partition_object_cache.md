# Partition object cache

`scripts/elisac_stage1.sh --rebuild` builds the compiler with an earlier build of itself. Most
of that build's time goes into LLVM: optimising the compiler's functions and turning them into
machine code. After a small edit, nearly all of those functions are the same as last time, so
nearly all of that work would produce the same bytes again. The partition object cache keeps
those bytes and reuses them.

The code is in [`codegen_parallel_emit_cache.elisa`](../../src/backend/target_machine/codegen_parallel_emit_cache.elisa).

## How a build uses it

A build that optimises in its emission processes (`ELISA_STAGE1_PARTITION_OPTIMIZE=1` with
`ELISA_STAGE1_JOBS` above one, at `-O1` or `-O2`) already splits the module into partitions,
compiles each in a process of its own and joins the objects with `ld -r`. With
`ELISA_STAGE1_PART_CACHE_DIR` naming a folder, it also:

1. computes a key for each partition just before its optimisation would start;
2. takes the partition's object from the folder when an entry with that key exists;
3. otherwise optimises and emits the partition as usual, then stores the object under its key.

The joined object is the same either way. The smoke test
[`partition_object_cache_smoke.sh`](../../test/parity/backend_and_llvm/native_backend_cases/partition_object_cache_smoke.sh)
checks this byte for byte, before and after an edit.

## What the key covers

The key is the SHA-256 of two things:

- **The partition's LLVM bitcode**, written with use-list order. It holds the partition's own
  functions, the declarations and attributes of everything they call, the bodies of small
  foreign functions copied in for inlining, the constants and globals they use, and the path of
  the source file, so a build of the same file from another place misses.
- **A recipe**: the cache's version, the pass pipeline, the target machine's triple, CPU,
  features and relocation model, the LLVM pass options set from the environment, the LLVM
  version, and whatever the caller adds in `ELISA_STAGE1_PART_CACHE_RECIPE`.

The rebuild adds a digest of the bootstrap's emitter, which is what a partition passes through
after its key is taken:

- the definitions under `src/backend` and in the standard library that the emitter uses, directly
  or through each other, without their comments, from the files that the compiler includes. A
  file of the standard library that it does not include costs no misses. `stage1_part_cache.py` begins at the functions
  that run once the key is taken and at those that set up the target machine and LLVM's options
  (`EMITTER_ROOTS`), and follows names: a definition that only shares its name with one in use
  counts too, which costs misses and never a wrong object. A name that brings in much of the code
  generator that way is worth changing;
- the functions of the standard library that the compiler names only in its texts, such as the one
  that lets a list grow: a program uses them without naming them;
- the bridge to LLVM (`src/backend/llvm_c_api` and the script that builds it);
- the LLVM libraries the bootstrap links.

The rest of the bootstrap (its parser, its semantic checks, its code generator, its driver) only
decides what bitcode it produces, and the bitcode is already in the key. So an edit to a message
in the code generator keeps every entry, and an edit to the code it generates misses where the
bitcode changes. An edit to the emitter misses everything once: on the rebuild after next, when
the edited compiler is the one doing the emission.

The key does not include the whole compiler binary. Each rebuild uses the previous product as
its bootstrap, so a key with the binary in it would never match twice.

## Why partitions stay the same after an edit

A cached build splits the module differently from an uncached one, so that a small edit
changes few partitions:

- **Boundaries depend on content, not on counts.** Functions are cut into partitions in module
  order, and a partition starts at a function chosen by a hash of that function's own name and
  size (`part_cache_starts_part`). An edit moves at most the boundary at the function it
  changes. Cutting the module into N equal shares instead would move every boundary after the
  edit.
- **No partition grows large.** A partition aims at about 20,000 instructions. When the hashes
  choose no boundary for a long stretch, a partition is also cut before the function that would
  take it past 40,000, so that an edit never recompiles a large partition. Such a cut depends
  on the size since the last boundary, so an edit can move it, but only up to the next
  boundary the hashes choose. A function that calls a chain of helpers only it calls stays in
  one partition with them, so that they can be inlined, unless that chain would hold more than
  40,000 instructions. Then each helper whose share of the chain (the helper and everything
  only it leads to) reaches 10,000 instructions heads a chain of its own
  (`part_cache_function_heads`): a helper that large gains little from being inlined, and
  without the cut a function that calls whole pipelines once each made every edit near it
  recompile a partition of over 70,000 instructions.
- **A partition holds only what it uses.** It is copied out of the module with just the
  declarations, constants and imported bodies its functions reach (`part_cache_clone`,
  `part_cache_trim`), and the local constants it copies lose their names, which count up in the
  order the whole module created them.
- **Types are named by what they hold.** The LLVM type of a packed enum's payload has the name of
  the enum and the variant, and that of a tuple the labels and the kinds of its elements
  (`record_type_name`). A number would change with every type that is added in front, and with it
  the bitcode of each partition that uses a later one.
- **Bridge names come from symbol names.** A local function that another partition calls gets
  a hidden global name, `elisa.part.n.<its name>`, rather than a name from its position in the
  module (`part_push_bridge_name`).

Partition 0 holds the module's globals and no functions.

## Scheduling

The partitions go into a pipe, the heaviest first. A forked root process first gives every
symbol that crosses partitions its bridge name, once for all partitions. It then starts
`ELISA_STAGE1_JOBS` worker lanes. Each lane takes the next partition from the pipe and:

1. Copies the partition out of the module (`part_cache_clone`): its own functions, the small
   functions of other partitions it may inline, the globals it defines or reads, and
   declarations of whatever those refer to. The copy works as `llvm::CloneModule` does, but
   creates only what the partition reaches.
2. Trims it and computes its key.
3. Links the cached object into place, or, in a forked process of its own, optimises and emits
   the partition and stores its object. Then it frees the copy.

A hit needs no process of its own. A lane holds the memory of the whole compiler, and forking
it for each of some two hundred partitions took longer than restoring every object.

Copying a partition costs in proportion to the partition. The uncached emission instead cuts a
whole copy of the module down to each partition, which costs in proportion to the module; with
the many small partitions the cache needs, that would cost more than the hits save.

## The folder

- Entries are `<key>.o`. A hit hard-links the entry to the partition's object file, or copies
  it when the folder is on another file system, and touches the entry.
- An entry is written to a temporary name and renamed into place, so a reader sees a whole
  object or nothing. Two builds that store the same key at once both store the same bytes.
- A folder that cannot be created or written only costs misses.
- After a successful rebuild, `stage1_rebuild.sh` (through `stage1_part_cache.py`) removes the
  least recently used entries until the folder holds at most `ELISA_STAGE1_PART_CACHE_MAX_MB`
  (default 2048). It also removes temporary files more than an hour old.

## Settings

| Variable | Meaning |
| --- | --- |
| `ELISA_STAGE1_PART_CACHE_DIR` | The cache folder. The rebuild uses `build/stage1-part-cache`; empty turns the cache off. |
| `ELISA_STAGE1_PART_CACHE_RECIPE` | Text added to every key. The rebuild sets it to the digest above. |
| `ELISA_STAGE1_PART_CACHE_MAX_MB` | The folder's size after a rebuild prunes it. |
| `ELISA_STAGE1_TIMINGS=1` | Each partition prints `stage1-part-cache: part N hit, W instructions` on stderr, or for a miss `part N miss, W instructions, T ms` with the time it took. |
