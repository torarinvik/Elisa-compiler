# Diagnostic output

The compiler writes each diagnostic to standard error as one line:

```
src/main.elisa:4:5-10: variable "count" expects i64, got static u8&
```

That is `PATH:LINE:COLSTART-COLEND: MESSAGE`. It is the shape Stage0 prints,
and the parity suite compares the two byte for byte. A diagnostic whose check
has no column span prints `PATH:LINE:` alone.

## The human format

Set `ELISA_DIAGNOSTIC_FORMAT=human` to get output meant for people. The first
line gains a severity label, `error:`, `warning:` or `note:`, and the source
line follows with a caret under the span:

```
src/main.elisa:4:5-10: error: variable "count" expects i64, got static u8&
  4 |     count: i64 = "three"
    |     ^^^^^
```

The first line still starts with `PATH:LINE:`, so editors and scripts that
jump to locations keep working. Tabs in the source line are copied into the
caret line, so the caret stays under the span. Semantic diagnostics and
parse errors both use it. Any other value of the variable, or none, gives the
default format.

It is an environment variable rather than a flag so that a tool can set it
for any compiler: one that predates the format ignores it. elisapkg sets it
for every build.

The code is in `src/driver/elisac_diagnostic_excerpt.elisa`, and
`test/parity/driver_and_tooling/emit_parity/human_diagnostic_format_smoke.sh`
checks both formats.
