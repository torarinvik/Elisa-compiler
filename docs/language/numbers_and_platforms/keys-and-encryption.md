# Keys and encryption: `HkdfSha256`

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

## What is checked

The cases in `test/differential/cases/cryptography/hkdf.elisa` are those of RFC 5869, and the same
inputs with SHA-512. Before it was added, HKDF gave the same keys as OpenSSL, through the Python
package `cryptography`, in 120,000 random cases for each hash. That its time depends only on
lengths, and that neither the secret nor the key between its two halves stays on the stack, is
checked as [the page on secrets](secrets-and-randomness.md) describes.
