# Keys and encryption: `X25519`, `HkdfSha256`

Nobody independent has audited these modules. What is checked about them stands at the end.

## Several keys from one secret

`std:cryptography/hkdf.elisa` makes keys from a secret, as RFC 5869 describes. `HkdfSha256` and
`HkdfSha512` have the same calls:

```elisa
include "std:cryptography/hkdf.elisa"

struct Directions:
    sending: u8[32]
    receiving: u8[32]

def directions(shared: view[u8], salt: view[u8]) -> Directions can[Abort.Panic]:
    keys: mutable Directions = Directions{sending: [], receiving: []}
    HkdfSha256::derive(shared, salt, "example v1: client to server", keys.sending[:])
    HkdfSha256::derive(shared, salt, "example v1: server to client", keys.receiving[:])
    keys
```

- Give every key a purpose of its own. Keys for different purposes have nothing to do with each
  other, and who learns one learns nothing about the next.
- The salt is random, may be known and may be empty. Both sides need the same one.
- Never start from a password. HKDF is fast, so whoever sees anything made from the key can try
  all likely passwords. The library has no function for passwords yet.
- One call fills at most `LONGEST` bytes: 8160 with SHA-256.

For many keys from one secret, `extract` once and `expand` for each. `extract` gives a
[`Secrets::Bytes`](secrets-and-randomness.md) that you `wipe`.

## Agreeing on a secret

With `std:cryptography/x25519.elisa` two sides that know each other's public keys work out the
same secret, which nobody can who only sees what they send (RFC 7748):

```elisa
include "std:cryptography/hkdf.elisa"
include "std:cryptography/x25519.elisa"

def session_key(own: X25519::SecretKey&, other: view[u8]) -> u8[32] error[KeyAgreementError] can[Abort.Panic, Memory.Allocate, Memory.Release]:
    shared: Secrets::Bytes = try X25519::agreed(own, other)
    key: mutable u8[32] = []
    HkdfSha256::derive(Secrets::exposed(&shared), "", "example v1: session", key[:])
    Secrets::wipe(move shared)
    key
```

- Make a key with `fresh_key` for every conversation, send `public_key` and `wipe` the key when
  both sides have the secret. What was said stays closed to whoever takes the device later.
- Nothing here tells you whose public key you received. Someone in between can hand each side a key
  of their own. Have the other side sign its key with [Ed25519](hashes-and-signatures.md), or
  compare the keys by other means.
- Put both public keys into the purpose or the salt when you derive keys, so that the keys belong
  to this one conversation.
- `agreed` refuses the few public keys that would give everybody the same secret. Take it as an
  attack and end the conversation.

## What is checked

The cases in `test/differential/cases/cryptography` are those of RFC 5869 and RFC 7748, and others
at the edges on which two implementations agree: every public key of small order, keys that are
not reduced, and HKDF's inputs with SHA-512. Before they were added, the functions here gave the
same answers as OpenSSL, through the Python package `cryptography`, in 120,000 random cases each.
That their time depends only on lengths, and that no secret stays in memory, is checked as
[the page on secrets](secrets-and-randomness.md) describes. One thing shows in the time of
`agreed`: whether it refused the other key, which its caller learns anyway.
