# Optionals in extern signatures

An optional `T?` is a tag and a payload. C has no such type, so an optional in a
native `extern` signature is accepted only when the payload is a pointer whose
null value is spare. The null pointer then means absent, which is the convention
a C lookup function already follows.

Payloads with a spare null:

- an `extern Name` handle type;
- an `extern resource`;
- a function type;
- a reference.

```elisa
extern Handle
extern lookup(name: cstr) -> Handle?
```

Every other payload is rejected, as a parameter or as a return type: integers,
floats, `bool`, `char`, `cstr`, string views, plain structs and enums, and
aliases of any of those.

```elisa
extern getenv(name: cstr) -> cstr?    # rejected: cstr has no spare null
```

Return the payload directly and model absence the way the C function does, with
a sentinel value or an out-parameter.

The rule covers the top-level type of each parameter and of the return. A generic
`extern` declares an Elisa function, not a C one, and is not checked. Neither is
any `extern` in a `.elisai` module interface.

Validation: `bash test/parity/backend_and_llvm/extern_abi/extern_optional_abi_smoke.sh` runs the accepted and
rejected forms against both compilers.
