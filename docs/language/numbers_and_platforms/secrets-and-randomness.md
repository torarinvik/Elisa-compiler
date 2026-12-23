# Secrets and random bytes: `Secrets`, `SystemRandom`

Nobody independent has audited these modules. What is proven about them and what is only
tested stands at the end of this page.

## Values that must stay secret

A secret gets out in two ways that no reading of the program's output shows. A program that
branches on it, or reads memory at a place that depends on it, takes a time that depends on it
too. And bytes that are left in memory are found there later. `std:cryptography/secrets.elisa`
has a type against each.

A `Secrets::Word` is a 64-bit number to compute with. It has `+ - * & | ^`, shifts by a count
that is not secret, `multiply_high`, and nothing whose time depends on the numbers. The compiler
refuses `==`, `<`, `if`, an index, a cast or a printed text of it. To choose by a secret, make a
`Secrets::Choice` and use `select`, which always computes both sides:

```elisa
include "std:cryptography/secrets.elisa"

def larger_entry(table: u64[8]&, place: Secrets::Word) -> Secrets::Word:
    wanted: Secrets::Choice[8] = Secrets::places[8](place)
    (Secrets::select(wanted[index], Secrets::word(table[index]), found) for index in 0..<8 with found: Secrets::Word = Secrets::word(0))
```

`revealed` and `answer` give the number or the yes and no as ordinary values. Use them where the
result is meant to be known, such as a finished signature.

A `Secrets::Bytes` keeps secret bytes and owns them alone:

```elisa
def used(key: view[u8]) -> u8 can[Memory.Allocate, Memory.Release, Abort.Panic]:
    secret: Secrets::Bytes = Secrets::kept(key)
    first: u8 = Secrets::exposed(&secret)[0]
    Secrets::wipe(move secret)
    first
```

- It is `linear`: a program in which one ends without `wipe`, on any path, does not compile.
- Its bytes lie at one place. `move` moves the address and leaves no copy behind.
- `exposed` and `writable` lend the bytes. A view kept past `wipe` is refused.
- `Secrets::equal` compares two rows of bytes in a time that tells only their length.

### What it does not do

- A panic, a failed contract among them, ends the program without wiping. So does a signal.
- `kept` copies. The bytes it copied from are yours to clear, with `Secrets::clear`. Memory that
  another language owns, such as a Python `bytes`, cannot be cleared from here.
- Registers, and what the system writes to its swap file or a crash report, are not cleared.
- Local variables are not cleared by themselves. A function that computes with secrets does its
  work in a function marked `@inline(never)` and calls `Secrets::clear_stack()` after it.
- Two things compile that should not, until the compiler refuses them: `secret.clone()`, which
  makes a second owner of the same memory, and a secret that is only borrowed within one
  expression, as in `Secrets::exposed(&Secrets::zeroes(32))[0]`, which is never wiped.

## Random bytes

`std:cryptography/system_random.elisa` asks the operating system:

```elisa
include "std:cryptography/system_random.elisa"

def nonce() -> u8[16] error[RandomnessError] can[Randomness.Draw, Abort.Panic]:
    try SystemRandom::array[16]()
```

`fill(view)` fills bytes of yours, `array[COUNT]()` gives a fixed array, `bytes(count)` a `darray`
and `secret(count)` a `Secrets::Bytes`. Where the system has no random bytes to give, all of them
raise `RandomnessError.Unavailable`. There is no weaker source behind them.

| System | Source |
| --- | --- |
| macOS and Apple's other systems | `CCRandomGenerateBytes` |
| Linux from 3.17, FreeBSD from 12 | `getrandom`, which waits after a start until the kernel is ready |
| Windows | `BCryptGenRandom` |

For simulations and shuffles that must come out the same again, use the generators of
`std:elisacore_rng.elisa`. Never make a key with those: whoever knows the seed knows the key.

## What is checked

`test/parity/runtime_library/cryptography/secrets_smoke.sh` checks on every run:

- on the machine code for arm64 and x86-64 at `-O2`, that `select`, `same`, a table read by a
  secret place and the field arithmetic of signing have no conditional branch;
- under valgrind on x86-64, at `-O0` and `-O2`, that no branch and no address depends on a secret,
  in HMAC and in making a key and signing too;
- that no eight bytes of a wiped secret are left in its memory, nor on the stack after
  `clear_stack`, at `-O0` and `-O2`;
- that the programs under `test/fixtures/cryptography/refused` do not compile.

Each of these has a counterexample that must fail. They hold for the compiled code that was
checked. Another processor or another version of LLVM needs them run again. Multiplication takes
the same time for all numbers on current arm64 and x86-64 processors, and not on some small ones.
On arm64 only those inner functions are checked, not whole signatures. Some processors, Apple's
among them, also fetch ahead what looks like an address in memory, which can show data to another
program on the same machine; nothing here switches that off.
Values are checked by `test/differential/cases/cryptography`.

`system_random_smoke.sh` beside it puts a stand-in in the place of the system's call, which is
interrupted, gives a few bytes at a time or gives none, and checks that every byte is asked for
and that a refusal reaches the caller. The calls themselves run on macOS and Linux. For Windows
and FreeBSD the module is compiled and has not been run.
