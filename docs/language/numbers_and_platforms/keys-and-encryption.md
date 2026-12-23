# Keys and encryption: `X25519`, `HkdfSha256`, `XChaCha20Poly1305`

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

## Hiding a message

A cipher here does two things at once: nobody without the key can read the message, and nobody can
change it unnoticed. When in doubt, take `XChaCha20Poly1305`:

```elisa
include "std:cryptography/xchacha20_poly1305.elisa"

error StorageError:
    Damaged

def locked(key: view[u8], name: view[u8], text: view[u8], output: mutable view[u8]) -> void error[RandomnessError] can[Randomness.Draw, Abort.Panic]:
    try XChaCha20Poly1305::seal(key, name, text, output)

def unlocked(key: view[u8], name: view[u8], sealed: view[u8], output: mutable view[u8]) -> usize error[StorageError] can[Abort.Panic]:
    count: usize = get XChaCha20Poly1305::open(key, name, sealed, output) else raise StorageError.Damaged
    count
```

- The key is 32 random bytes, from [`SystemRandom`](secrets-and-randomness.md) or from HKDF.
- `output` of `seal` is `ADDED_BYTES`, 40, longer than the message. That of `open` may be as long
  as what is opened, and the answer tells how much of it is the message.
- `open` gives nothing until it knows that all of it is genuine. A refusal leaves `output` as it was.
- The second argument is not hidden but protected. Say there what the message belongs to, such as
  the name of a file: moved elsewhere, it does not open.
- The length of a message shows. So does that a message is repeated or an old one is put back.

### The nonce

Every message under one key needs a nonce, a number of its own. It need not be secret. If one key
seals two messages under one nonce, both ciphers here break: whoever sees the two learns how they
differ, which often tells both, and can forge messages from then on.

| Form | Who chooses the nonce |
| --- | --- |
| `XChaCha20Poly1305::seal` | The function draws 24 random bytes for each message and puts them before it. So many are possible that none comes twice. |
| `ChaCha20Poly1305::send` | The `Sender` counts its messages. It takes its key over, so that no other counter can start with it. |
| `seal_with_nonce` of either | You. Only for a protocol that prescribes the nonce, and never twice with one key. |

12 bytes are too few to draw at random for many messages, so do not do that with
`ChaCha20Poly1305::seal_with_nonce`.

### A conversation

For messages in order, between two sides that have just agreed on keys, a counter also shows when
one is left out, repeated or put elsewhere. `std:cryptography/chacha20_poly1305.elisa`:

```elisa
include "std:cryptography/chacha20_poly1305.elisa"

def carried(key_of_sender: Secrets::Bytes, key_of_receiver: Secrets::Bytes, message: u8[8]) -> bool can[Abort.Panic, Memory.Release]:
    sender: mutable ChaCha20Poly1305::Sender = ChaCha20Poly1305::begin_sending(move key_of_sender)
    receiver: mutable ChaCha20Poly1305::Receiver = ChaCha20Poly1305::begin_receiving(move key_of_receiver)
    sealed: mutable u8[24] = []
    _ = get ChaCha20Poly1305::send(&sender, "", message[:], sealed[:]) else panic("no numbers left")
    opened: mutable u8[8] = []
    count: usize = get ChaCha20Poly1305::receive(&receiver, "", sealed[:], opened[:]) else 0
    ChaCha20Poly1305::end_sending(move sender)
    ChaCha20Poly1305::end_receiving(move receiver)
    count == 8
```

Give each direction of each conversation a key of its own, from HKDF, and never store it: a
sender made again from a stored key would count from nought again.

## What is checked

The cases in `test/differential/cases/cryptography` are those of RFC 5869, RFC 7748, RFC 8439 and
the draft of XChaCha20, and others at the edges on which two implementations agree: every public
key of small order, keys that are not reduced, and HKDF's inputs with SHA-512. Before they were
added, the functions here gave the same answers as OpenSSL, through the Python package
`cryptography`, in 120,000 random cases each. That their time depends only on lengths, and that no
secret stays in memory, is checked as [the page on secrets](secrets-and-randomness.md) describes.
Two things show in the time, both of which a caller learns anyway: whether `agreed` refused the
other key, and whether a message was genuine.
