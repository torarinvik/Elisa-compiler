# Integer overflow and division

Signed `+`, `-` and `*` (`i8` to `i64`, `isize`) **trap** on two's-complement overflow by
default. This applies at every optimization level, `-O0` through `-O3`. The check lowers to
`llvm.s{add,sub,mul}.with.overflow` followed by a branch to `llvm.trap`, so an overflowing
program stops with `SIGTRAP` (exit status 133 in a shell). It never continues with a wrong
value.

Unsigned arithmetic wraps, as in stage0. Modular unsigned arithmetic is routinely
intentional, for example in hashes and ring counters. Shifts are not affected by any of this.

`number.abs()` has the number's own type and does not trap. The smallest value of a signed
type has no positive counterpart there and stays itself, as with `abs_i64` of the standard
library.

## Division and remainder

`/`, `%`, `/=` and `%=` on whole numbers have two cases without an answer.

- **A divisor of zero** stops the program with `llvm.trap`, as an overflow does. This holds for
  every signed and unsigned type, at every optimization level and in both overflow modes, since
  wrapping gives a division by zero no meaning.
- **The smallest number of a signed type divided by -1** is one more than the type holds. In
  `trap` mode the quotient and the remainder both stop the program. In `wrap` mode the quotient
  is the smallest number again and the remainder is 0.

```elisa
def share(total: i64, parts: i64) -> i64:
    return total / parts        # stops when parts is 0
```

Neither needs a permission, like every overflow. A constant zero divisor is refused when the
program is compiled. Division of floating point numbers does not change: it gives an infinity
or NaN.

No divisor is tested where it is a constant other than zero (and -1 for a signed type). The
optimizer also removes a test that a contract, a branch or the range of a loop has settled,
such as `requires parts > 0`. A refinement type alone does not settle it, since
a value that the compiler could not prove to obey the law may still reach the division.

A `metal` function on the GPU cannot stop the program. There a division by zero is not
checked, and Metal leaves its result open.

## `-foverflow=trap|wrap`

| Mode | How to select it | Signed `+ - *` lowers to | Smallest number by -1 |
|---|---|---|---|
| `trap` (default) | no flag, `-foverflow=trap`, or `ELISACORE_OVERFLOW=trap` | checked intrinsic + trap | trap |
| `wrap` | `-foverflow=wrap` or `ELISACORE_OVERFLOW=wrap` | plain `add`/`sub`/`mul`, **no `nsw`** | wraps |

- **Scope.** The mode applies to the whole compilation unit.
- **Wrap semantics.** `wrap` gives defined two's-complement wraparound. The flag deliberately
  omits `nsw`, which would turn an overflow into poison that the optimizer may exploit.
- **Env mirror.** `ELISACORE_OVERFLOW` is read by *value*. Only the exact string `wrap` turns
  checks off. An empty, misspelled (`Wrap`) or unknown value keeps the trapping default.
- **Precedence.** An explicit `-foverflow=trap` overrides an inherited `ELISACORE_OVERFLOW=wrap`.
- **Invalid modes.** Any other `-foverflow=` spelling is rejected as an unknown flag.

Use `wrap` only for a build whose arithmetic has been shown not to overflow, or where
wraparound is acceptable. It removes a runtime safety check. The static verifier's
"signed arithmetic does not overflow" assumption is backed at run time only in `trap`
mode.

## Difference from stage0

stage0 has no flag. It chooses by optimization level:

- It traps at `-O0`, or when contracts are forced.
- It wraps from `-O1` up.

This makes stage0 `-O0` equal to stage1's default, and stage0 `-O2` equal to stage1's
`-foverflow=wrap`. `test/parity/backend_and_llvm/arithmetic/overflow_mode_smoke.sh` checks both pairings.

stage0 does not check divisions at all. It leaves a zero divisor to the processor, so on arm64
`7 / zero` is 0 and `7 % zero` is 7 there, and an optimized program gives any number.

stage1 keeps trapping at `-O2` on purpose: an optimized build is not allowed to be less
safe than a debug build unless you explicitly ask for it.

## Tests

`test/parity/backend_and_llvm/arithmetic/overflow_mode_smoke.sh` computes `i64::MAX + 1` from a runtime value and
checks all of the following:

- It traps under the default, under `-foverflow=trap`, and under `-foverflow=trap` with
  `ELISACORE_OVERFLOW=wrap` inherited. Each case is run at `-O0` and at `-O2`.
- It wraps to a negative value under `-foverflow=wrap` and under the env mirror.
- The IR in wrap mode has no `with.overflow` and no `nsw`.
- `-foverflow=saturate` is rejected.

`test/parity/backend_and_llvm/arithmetic/integer_division_smoke.sh` runs each undefined
division at `-O0` and `-O2` in both modes, checks the quotients of every type and sign, and
checks that optimized code tests no divisor that a constant, a branch, a contract or a range
has settled.
