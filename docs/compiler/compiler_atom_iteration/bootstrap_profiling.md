# Bootstrap profiling under the 30-second cap

The 2026-10-21 continuation added bounded profiling in the sibling Go bootstrap:
`ELISACORE_CPUPROFILE_SECONDS` and `ELISACORE_MEMPROFILE_SECONDS` flush their
respective profiles before the external timeout. The existing profile paths still
come from `ELISACORE_CPUPROFILE` and `ELISACORE_MEMPROFILE`.

An 18-second allocation sample exposed about 832 MB of temporary token slices in
proof-cache alpha normalization. A streaming scanner preserves canonical cache
keys and passes malformed-input, capture, solver-parity, and cache-integrity checks.
A subsequent 18-second sample recorded 3.57 GB allocated versus 4.51 GB previously;
these are partial samples, not total-build or elapsed-time results. The small-query
benchmark now reports 936 B/op and 3 allocations (previously 1,656 B/op and 7).

Packed-store type discovery now remembers each type's shallowest visited depth,
so shared DAGs are not repeatedly expanded. Tests cover cycles, distinct roots,
and a shorter revisit that must still discover a root within the depth budget.
The lexer capacity estimate changed from source bytes / 4 to / 7: the driver
measured 23,086,542 source bytes, 3,142,013 tokens, and capacity 5,771,635 before,
versus capacity 3,298,077 after. Lexer tests pass; denser inputs still grow normally.
Resolved pointer-free records and integer enums can also answer empty lazy
provenance summaries from their type. Reference, owning, generic, unresolved, and
recursive types retain the ordinary inference path. Regression tests verify body
diagnostics still run, including an invalid callee returning a scalar record.

Full O0 driver bootstrap attempts still reach the 30-second limit during body
analysis. A warm proof-cache comparison also timed out. Precompute inference still
measured about 6.53 seconds after these changes, so no end-to-end timing improvement
or successful current stage1 rebuild is established. The
[partition object cache](../partition_object_cache.md) starts after analysis and
cannot bypass that remaining gate.

`test/breadth/check_native.elisa` is a native diagnostic driver for the complete
current `Semantic::check` entry point; `scripts/development_probes/expand_source_probe.py` prepares an
include-expanded stdin unit with an optional physical-line map. This diagnostic
route is separate from strict full-bootstrap qualification.

The sibling bootstrap's `ELISA_STORE_PAYLOAD_TRACE=1` emits only failed
program-lived-payload proof paths. Set it to a declaration-name prefix instead to
filter the output. Each record names the source/target parameters, failure reason,
expression position/kind, and already-recorded expression type (or `<missing>`).
Tracing never resolves a type or runs an extra proof to fill a missing entry.
