# Hashes, codes and signatures: `Sha256`, `Sha512`, `HmacSha256`, `HmacSha512`, `Ed25519`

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

## Codes that only a key can make

A hash shows that a message was not damaged, not that nobody replaced it: anyone can hash
another one. HMAC mixes a key into the hash, so only those who know the key can make the code of
a message, or check it. `std:cryptography/hmac.elisa` has `HmacSha256`, whose codes are 32 bytes,
and `HmacSha512` with 64:

```elisa
include "std:cryptography/hmac.elisa"

def sent(key: view[u8], message: view[u8]) -> u8[32] can[Abort.Panic]:
    HmacSha256::code(key, message)

def genuine(key: view[u8], message: view[u8], code: view[u8]) -> bool can[Abort.Panic]:
    HmacSha256::verified(key, message, code)
```

- The key may have any length. Take one from [`SystemRandom`](secrets-and-randomness.md), 32 or
  64 bytes long. Whoever sees one code can try short keys and words against it.
- Compare codes with `verified`. A loop that stops at the first difference tells a stranger, by
  its time, how many bytes of a guess were right. A code of the wrong length is refused at once.
- Two sides that share the key can both make codes, so a code does not show a third party who
  made it. Sign for that.

A message in parts goes through `begin`, `update` and `finish`, or `check` in place of `finish`
to compare. The progress is a [secret](secrets-and-randomness.md) and the compiler insists that it
ends: with one of the two, or with `abandon`.

```elisa
def sent_in_two(key: view[u8], first: view[u8], second: view[u8]) -> u8[32] can[Abort.Panic, Memory.Allocate, Memory.Release]:
    progress: mutable HmacSha256::Progress = HmacSha256::begin(key)
    progress <- HmacSha256::update(move progress, first)
    progress <- HmacSha256::update(move progress, second)
    HmacSha256::finish(move progress)
```

`begin` allocates one small piece of memory and the end frees it. `code` and `verified` allocate
nothing.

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

## What is checked

The cases in `test/differential/cases/hashes_and_signatures` and `cryptography` are published ones
and ones at the edges; for HMAC those of RFC 4231. Before it was added, HMAC gave the same
answers as OpenSSL, through the Python package `cryptography`, in 120,000 random cases for each
function. That its time depends only on lengths, and that nothing of the key stays in memory, is
checked as [the page on secrets](secrets-and-randomness.md) describes. Nobody independent has
audited these modules.
