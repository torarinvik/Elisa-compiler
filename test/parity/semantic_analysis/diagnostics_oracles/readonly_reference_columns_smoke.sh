#!/usr/bin/env bash
# Readonly path mutations identify the failing field or index operation.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
report=$(ELISA_REPORT_COLUMNS=1 "$RPT" < "$REPO_ROOT/test/fixtures/diagnostics/references/reference_capabilities/ref_readonly_path.pos.elisa")
grep -Fq 'L8:6-7 cannot mutate through readonly ref' <<< "$report"
report=$(ELISA_REPORT_COLUMNS=1 "$RPT" < "$REPO_ROOT/test/fixtures/diagnostics/references/reference_authority_and_writes/readonly_ref_module_qualified.neg.elisa")
grep -Fq 'L8:6-7 cannot mutate through readonly ref' <<< "$report"
grep -Fq 'L14:6-7 cannot mutate through readonly ref' <<< "$report"
report=$(ELISA_REPORT_COLUMNS=1 "$RPT" < "$REPO_ROOT/test/fixtures/diagnostics/references/reference_capabilities/ref_builtin_struct_field.pos.elisa")
grep -Fq 'L18:11-12 cannot mutate through readonly ref' <<< "$report"
report=$(ELISA_REPORT_COLUMNS=1 "$RPT" <<'ELISA'
# Mutable elements grant no authority to replace the view or write other fields.
struct Descriptor:
    output: (mutable view[i32])
    input: view[i32]
    inline_values: i32[1]

def replace(descriptor: Descriptor&) -> void:
    descriptor.output <- descriptor.output

def overwrite_input(descriptor: Descriptor&) -> void can[Abort.Panic]:
    descriptor.input[0] <- 1

def overwrite_inline(descriptor: Descriptor&) -> void can[Abort.Panic]:
    descriptor.inline_values[0] <- 1

def main() -> i32:
    0
ELISA
)
grep -Fq 'L8:15-16 field "output" is immutable' <<< "$report"
grep -Fq 'L11:15-16 cannot mutate through readonly ref' <<< "$report"
grep -Fq 'L14:15-16 cannot mutate through readonly ref' <<< "$report"
echo 'readonly reference columns OK'
