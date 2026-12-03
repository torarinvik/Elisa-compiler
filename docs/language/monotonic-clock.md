# Measuring elapsed time: `monotonic_microseconds`

`monotonic_microseconds() -> u64`, from `std:elisacore_runtime_clock.elisa`, reads a
clock that only moves forward: microseconds since a fixed point the system chooses
(usually when it booted). Setting the wall clock does not change it, so the difference
between two readings is the time that passed between them. Use it to measure how long
something took or to give up after a timeout; it does not tell the time of day.

```elisa
include "std:elisacore_runtime_prelude.elisa"
include "std:elisacore_runtime_clock.elisa"

def waited_too_long(started: u64, limit_microseconds: u64) -> bool:
    monotonic_microseconds() - started > limit_microseconds
```

The caller needs no capability: the function reads the system clock inside its own
`can Time.Read:` block. It exists on macOS, Linux and FreeBSD (`clock_gettime` with
`CLOCK_MONOTONIC`) and on Windows (`QueryPerformanceCounter`); a WebAssembly target
has no definition of it.
