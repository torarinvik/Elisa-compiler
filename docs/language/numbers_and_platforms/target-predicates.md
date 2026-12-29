# Platform branches: `static if` and the target predicates

A program that runs on several systems often needs a different declaration or a
different statement per system: a C struct whose layout differs between POSIX and
Windows, a system call that only one of them has. `static if` picks one branch while
the program is compiled, for the target it is compiled for (the host, or the
`-target-triple` you pass), and the other branches are not compiled at all.

```elisa
static if ELISA_TARGET_OS_WINDOWS:
    struct PollEntry layout(c):
        descriptor: u64
        events: i16
        returned: i16
static else:
    struct PollEntry layout(c):
        descriptor: i32
        events: i16
        returned: i16
```

Only the declarations of the branch the target takes exist. A struct, enum, type
alias, const or function declared in several branches has the definition of the taken
branch, whichever branch comes first in the file, at top level and inside a module's
`public:` and `private:` sections. Chains use `static elif` and `static else`.

A condition takes integers of every width, constants of them, target predicates, comparisons and
`and`, `or`, `not`. A name that nothing declares is an error in any condition. A condition that the
compiler cannot work out, such as one on a float, a text or a call, stops the build; it never counts
as false. A condition is not asked for after the branch that is taken, or inside a branch that is
left out.

## The predicates

Each predicate is a constant that is true (1) or false (0) for the target.

| Predicate | True when the target is |
| --- | --- |
| `ELISA_TARGET_OS_MACOS` | macOS or another Apple system (iOS, tvOS, watchOS, visionOS) |
| `ELISA_TARGET_OS_LINUX` | Linux |
| `ELISA_TARGET_OS_WINDOWS` | Windows |
| `ELISA_TARGET_OS_FREEBSD` | FreeBSD |
| `ELISA_TARGET_OS_POSIX` | macOS, Linux, FreeBSD or WASI |
| `ELISA_TARGET_OS_WASI`, `ELISA_TARGET_OS_WASM` | WebAssembly |
| `ELISA_TARGET_ARCH_X86_64` | an x86_64 (amd64) processor |
| `ELISA_TARGET_ARCH_ARM64` | an arm64 (aarch64) processor |
| `ELISA_TARGET_ARCH_WASM`, `ELISA_TARGET_ARCH_WASM32`, `ELISA_TARGET_ARCH_WASM64` | WebAssembly, and its 32- or 64-bit form |
| `ELISA_TARGET_LITTLE_ENDIAN` | a processor that stores the least significant byte of an integer first |
| `ELISA_TARGET_BIG_ENDIAN` | a processor that stores the most significant byte first |

Exactly one of the two byte-order predicates is true. The big-endian targets are those
whose triple's architecture is `aarch64_be`, `arm64_be`, `armeb`, `mips` or `mips64`
(not the `el` forms), `powerpc`, `powerpc64` or `ppc` (not the `le` forms), `s390x`,
`sparc` or `bpfeb`. Every other target, and every host the compiler runs on, is
little-endian. The Stage0 bootstrap compiler does not define the byte-order
predicates yet, so the compiler's own sources cannot use them.

The older names `PLATFORM_APPLE`, `PLATFORM_DARWIN`, `PLATFORM_LINUX`,
`PLATFORM_WINDOWS`, `PLATFORM_FREEBSD`, `PLATFORM_WASM`, `ARCH_X86_64`, `ARCH_ARM64` and
`ARCH_WASM32` mean the same as the matching `ELISA_TARGET_` predicates.

## Stopping the build for an unsupported target

`static error("message")` inside a taken branch stops the build with that message,
pointing at the `static error` line. In a branch the target does not take it does
nothing. It may stand wherever a declaration or a statement may: at top level, in a
module's `public:` or `private:` section, or in a function body.

```elisa
module Wire:
    public:
        static if ELISA_TARGET_BIG_ENDIAN:
            static error("the wire format needs a little-endian target")
```

Building this for `aarch64_be-unknown-linux-gnu` reports
`FILE:4:13-19: static error: the wire format needs a little-endian target`; building it
for any little-endian target succeeds.
