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
    can Time.Read:
        monotonic_microseconds() - started > limit_microseconds
```

Reading the clock is the effect `Time.Read`. The function grants it around its own
system calls, and, as with every local grant, the effect stays visible to its callers:
wrap a call in `can Time.Read:` as above. Stage0 warns about a call without that grant
(`requires can[Time] and has no explicit local effect grant`); Stage1 does not check it
yet. The function exists on macOS, Linux and FreeBSD (`clock_gettime` with
`CLOCK_MONOTONIC`) and on Windows (`QueryPerformanceCounter`); a WebAssembly target
has no definition of it.

`monotonic_clock_read(clock, &time)` reads any clock of the system by its number into a
`MonotonicClockTime`, in seconds and nanoseconds, and returns nought on success. The number
of the clock above is `MONOTONIC_CLOCK_ID`. Windows also has `THREAD_CPU_CLOCK_ID`, the
processor time the calling thread has used, in steps of about 16 milliseconds.
