# Qualifying gate checks with seeded faults

A gate check earns its time by failing for a compiler defect that no cheaper check catches.
This folder holds the evidence for that: a table of small, deliberate defects and a tool that
plants each one, rebuilds the compiler and records which checks notice.

Use it before you remove a check, shrink the set of programs a check sweeps, or add a check
that is meant to close a gap.

## The fault table

[`faults.tsv`](faults.tsv) has one row per fault:

| Column | Meaning |
| --- | --- |
| `id` | A short name, `f01` onwards. |
| `area` | The part of the compiler or the kind of harm: `lexer`, `wrong answer`, `invalid IR`, `bundle-reader` and so on. |
| `file` | The compiler source the fault changes. |
| `old`, `new` | The text to replace and its replacement. `old` must occur exactly once in the file. |
| `expected_effect` | What the fault makes the compiler do, in one sentence. |

Add a row when a real defect slips past the gate: the row keeps the gate honest about that
kind of defect from then on.

## Replaying faults

[`replay_faults.py`](replay_faults.py) plants one fault at a time in a checkout reserved for
it, builds that checkout's Stage1 product from a clean bootstrap, runs the checks you name and
restores the source. Its header gives the arguments. It appends one row per fault and check
to a results table: `caught`, `missed`, or `build-failed` when the faulted compiler does not
even build.

## What the evidence must show

- **Removing a check.** Every fault it catches is also caught by a check that stays.
- **Sweeping fewer programs.** Every fault the whole sweep catches is caught by the programs
  that remain. The bundle reader check
  (`ir_schema_interop_smoke.sh`) is the model: each `bundle-reader` fault makes the reader
  disagree with Stage0 on any one bundle of ordinary size, so the check reads the bundles of
  the report programs and the standard library instead of every program in the repository.
- **Adding a check.** A fault that every existing check misses is caught by the new one.

A check that only repeats another check's build and comparison needs no replay: say which
check it repeats when you remove it.
