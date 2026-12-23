# Hashes and signatures: `Sha256`, `Sha512`, `Ed25519`

A hash turns a message of any length into a short digest that no other message is known to
share. `std:sha256.elisa` gives 32 bytes and `std:sha512.elisa` 64:

```elisa
include "std:sha256.elisa"

def digest_of(message: view[u8]) -> u8[32] can[Abort.Panic]:
    Sha256::digest(message)
```

A message that arrives in parts, such as a file read block by block, need not be held whole.
`begin` starts, `update` adds a part of any length, and `finish` gives the same digest as the
whole message would:

```elisa
include "std:sha512.elisa"

def digest_of_two(first: view[u8], second: view[u8]) -> u8[64] can[Abort.Panic]:
    progress: mutable Sha512Progress = Sha512::begin()
    progress <- Sha512::update(progress, first)
    progress <- Sha512::update(progress, second)
    Sha512::finish(progress)
```

`update` and `finish` take the progress over. Give them `progress.clone()` to go on from the
same point again. None of these calls allocates.

On macOS `Sha256` is the system's own, CommonCrypto, which uses the processor's instructions for
it and is about twelve times as fast. Elsewhere it is `PortableSha256` from
`std:sha256_portable.elisa`, which has the same calls and gives the same digests on every system.

## Checking a signature

`std:ed25519.elisa` tells whether a message was signed by the holder of a key:

```elisa
include "std:ed25519.elisa"

def trusted(key: view[u8], message: view[u8], signature: view[u8]) -> bool can[Abort.Panic]:
    Ed25519::verified(key, message, signature)
```

A key is 32 bytes and a signature 64; any other length is refused like a wrong signature. The
module only verifies. It makes no keys and no signatures, and it must not be given secret data,
because the time it takes depends on its operands.

The decision is that of OpenSSL: RFC 8032's equation without the cofactor, compared byte for
byte, with an S that is not below the group's order refused. Like OpenSSL, and unlike the
decoding in RFC 8032, it accepts a key whose y coordinate is not reduced, or that sets the sign
bit where x is zero. Only keys of small order can have a valid signature in such a form. Anyone
can sign for a key of small order, in its prescribed form too, so do not trust a key only
because a signature verifies under it.

Checked by the cases in `test/differential/cases/hashes_and_signatures`.
