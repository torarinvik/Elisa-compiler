# Text report cases

The compiler can print several text reports about a program instead of compiling it:

| Report | What it prints |
| --- | --- |
| `-emit ast` | Each declaration with its parameter and statement counts. |
| `-emit doc` | Markdown documentation of the program's modules and functions. |
| `-emit fmt` | The program after parsing and region inference, as source text. |
| `-emit iface` | The public interface: types, and functions as `extern` declarations. |
| `-emit header` | The C header for the functions the program exports. |
| `-emit lowered` | The program after its methods and regions are made explicit. |
| `-emit progress` | Which loops have evidence that they finish, and the warnings for the rest. |
| `-emit unsafe` | Which functions hold which `Unsafe.*` capabilities. |
| `-emit interpret` | The value `main` returns, after building and running the program. |

[`emit_report_expected_smoke.sh`](../../parity/driver_and_tooling/emit_parity/emit_report_expected_smoke.sh)
checks each report against the output written here. The expected outputs are the
specification: they were reviewed when they were written, and a change to one must be a
change someone meant to make.

## Layout

- [`programs/`](programs/) holds small programs written for the reports: declarations,
  nested and reopened modules, `using` and `from … import` in different scopes, static
  branches, refinements and automatic regions.
- `expected/REPORT/NAME.txt` is what `-emit REPORT` must print for the program `NAME.elisa`.
  The program is the one file of that name under `test/fixtures` or `test/repro`: the
  reports above mostly use `programs/`, while `header`, `unsafe` and `progress` use
  regression programs that export functions, hold unsafe capabilities or contain loops.

A report only checks the programs it has an expected file for. Programs are compiled from
the repository root, and the repository root is dropped from any absolute path a report
prints, so the files read the same in every checkout.

## Adding or changing a case

1. To add a case, create an empty `expected/REPORT/NAME.txt` for a program `NAME.elisa`.
2. Record Stage1's output:

       test/parity/driver_and_tooling/emit_parity/emit_report_expected_smoke.sh --update REPORT

3. Read `git diff test/fixtures/emit_reports` and check every line against the program.
   Where Stage1's output is wrong, write the correct output into the file, and fix the
   compiler so the check passes.

To compare a report with Stage0's while reviewing, run both compilers on the program with
`-emit REPORT` and diff the results.
