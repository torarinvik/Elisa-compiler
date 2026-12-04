#!/usr/bin/env bash
# Two-compiler parity for a `::`-QUALIFIED error set in a function header.
#
# `error[Backend::SceneError]` names the set SceneError; Backend is a MODULE prefix. Four
# parser scans read the single Ident right after `[`, so every one of them recorded the
# module and dropped the set:
#   * header_error_family        -> the family a callee propagates
#   * capture_header_error_families -> the families the caller declares
#   * signature_error_set_name   -> the backend's error-ABI selection
#   * scan_legacy_error_syntax   -> the removed `error[Set.*]` deprecation
#   * the protocol-method scan    -> the families a protocol declares (3900000064)
# The first two together produced "cannot propagate Backend from a function returning
# SceneError" on code stage0 accepts -- and from inside a NESTED module the qualified
# spelling is the only one stage0 accepts, so this was not avoidable by rewriting. The
# protocol scan failed BOTH ways at once: it recorded every path segment, so a qualified
# IMPL method was flagged for raising `Backend`, while a genuinely extra family was masked
# by the widened set.
#
# Only the two sentences below are compared; whole-message-set parity lives in
# diagnostics_diff.sh.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
python3 "$REPO_ROOT/test/proofs/semantic_error_handling/catch_and_raise/check_ambiguous_error_variant_offset_identity.py"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failed=0
checked=0

# Line-tagged so a rule that reports the RIGHT count on the WRONG line still mismatches.
check_case() {
    local name="$1" source="$2" stage0_physical_line="${3:-}" logical_line="${4:-}"
    checked=$((checked + 1))
    printf '%s' "$source" > "$WORK/$name.elisa"
    local s0 s1
    s0="$("$ELISACORE_BIN" -emit semantic "$WORK/$name.elisa" 2>&1 >/dev/null \
        | grep -E 'cannot propagate |is no longer supported|not declared in the protocol' \
        | sed -E -e 's#^.*:([0-9]+):[0-9]+[^:]*: (cannot propagate|error\[Set).*#\2 \1#' \
                 -e 's#^[^:]*:([0-9]+):[0-9]+[^ ]* impl method .*not declared in the protocol.*#implerror \1#' | sort)"
    s1="$("$RPT" < "$WORK/$name.elisa" \
        | grep -E 'cannot propagate |is no longer supported|not declared in the protocol' \
        | sed -E -e 's#^  L([0-9]+) (cannot propagate|error\[Set).*#\2 \1#' \
                 -e 's#^  L([0-9]+) impl method .*not declared in the protocol.*#implerror \1#' | sort)"
    if [[ -n "$stage0_physical_line" ]]; then
        s0="$(sed -E "s/^implerror $stage0_physical_line$/implerror $logical_line/" <<< "$s0")"
    fi
    if [ "$s0" != "$s1" ]; then
        failed=$((failed + 1))
        printf 'qualified-error-set mismatch: %s\n  stage0: %s\n  stage1: %s\n' \
            "$name" "${s0//$'\n'/ | }" "${s1//$'\n'/ | }" >&2
    fi
}

# RaiseDestinationMismatch and LambdaRaiseMismatch have custom Stage1 sentences outside
# the shared try/impl diagnostic comparison above. Assert their precise source lines so
# these regressions cannot silently pass without emitting a diagnostic.
check_stage1_raise_mismatch() {
    local name="$1" source="$2" expected_line="$3"
    checked=$((checked + 1))
    printf '%s' "$source" > "$WORK/$name.elisa"
    local report
    report="$("$RPT" < "$WORK/$name.elisa")"
    local mismatches
    mismatches="$(printf '%s\n' "$report" | grep -E '^[[:space:]]*L[0-9]+ raise cannot propagate tag ' || true)"
    if ! [[ "$mismatches" =~ ^[[:space:]]*L${expected_line}\ raise\ cannot\ propagate\ tag\  ]] || [[ "$mismatches" == *$'\n'* ]]; then
        failed=$((failed + 1))
        printf 'qualified-error-set missing raise mismatch: %s (expected line %s)\n' \
            "$name" "$expected_line" >&2
    fi
}

check_stage1_impl_subset_extra() {
    local name="$1" source="$2" expected_line="$3"
    checked=$((checked + 1))
    printf '%s' "$source" > "$WORK/$name.elisa"
    local report
    report="$("$RPT" < "$WORK/$name.elisa")"
    if ! printf '%s\n' "$report" | grep -Eq "^[[:space:]]*L${expected_line} impl method" \
        || ! printf '%s\n' "$report" | grep -Fq 'raises error `Fault` not declared in the protocol'; then
        failed=$((failed + 1))
        printf 'qualified-error-set missing protocol subset diagnostic: %s (expected line %s)\n' \
            "$name" "$expected_line" >&2
    fi
}

# SILENT: the qualified spelling names the same set the bare one does.
check_case nested_module_qualified $'module Backend:\n    public:\n        error SceneError:\n            Capacity\n\n    private:\n        module Recording:\n            public:\n                def record(n: i64) -> void error[Backend::SceneError]:\n                    raise Backend::SceneError.Capacity if n > 10\n\n    public:\n        def submit(n: i64) -> void error[SceneError]:\n            try Recording::record(n)\n\ndef main() -> i64:\n    return 0\n'
check_case qualified_both_sides $'module Backend:\n    public:\n        error SceneError:\n            Capacity\n\n        def record(n: i64) -> void error[Backend::SceneError]:\n            raise Backend::SceneError.Capacity if n > 10\n\ndef submit(n: i64) -> void error[Backend::SceneError]:\n    try Backend::record(n)\n\ndef main() -> i64:\n    return 0\n'
check_case qualified_multi_family $'module Net:\n    public:\n        error SendError:\n            Refused\n\n        error RecvError:\n            Empty\n\n        def send(n: i64) -> void error[Net::SendError]:\n            raise Net::SendError.Refused if n > 10\n\n        def recv(n: i64) -> void error[Net::RecvError]:\n            raise Net::RecvError.Empty if n > 10\n\ndef relay(n: i64) -> void error[Net::SendError, Net::RecvError]:\n    try Net::send(n)\n    try Net::recv(n)\n\ndef main() -> i64:\n    return 0\n'
check_stage1_raise_mismatch qualified_single_family_raise_mismatch $'module Net:\n    public:\n        error SendError:\n            Refused\n\n        error RecvError:\n            Empty\n\n        def send(n: i64) -> void error[Net::SendError]:\n            raise Net::RecvError.Empty if n > 10\n\ndef main() -> i64:\n    return 0\n' 10
check_stage1_raise_mismatch qualified_lambda_raise_identity $'module Provider:\n    public:\n        error Fault:\n            Bad\n\nmodule Peer:\n    public:\n        error Fault:\n            Bad\n\n        def consume(callback: fn() -> i64 error[Provider::Fault]) -> i64 error[Provider::Fault]:\n            return try callback()\n\ndef bad() -> i64 error[Provider::Fault]:\n    return Peer::consume((fn() => raise Peer::Fault.Bad))\n\ndef good() -> i64 error[Provider::Fault]:\n    return Peer::consume(fn() => raise Provider::Fault.Bad)\n\ndef main() -> i64:\n    return 0\n' 15
check_case bare_unchanged $'error DiskError:\n    Full\n\ndef write_one(n: i64) -> void error[DiskError]:\n    raise DiskError.Full if n > 10\n\ndef write_all(n: i64) -> void error[DiskError]:\n    try write_one(n)\n\ndef main() -> i64:\n    return 0\n'

# FIRES: family leaves alone must not equate Provider::Fault with Peer::Fault when
# their variants differ. Check both direct `try` propagation and polymorphic wrapper return.
check_case same_leaf_fault_different_modules $'module Provider:\n    public:\n        error Fault:\n            Available\n\nmodule Peer:\n    public:\n        error Fault:\n            Busy\n\ndef get() -> i64 error[Provider::Fault]:\n    raise Provider::Fault.Available\n\ndef wrap[errorset R](f: fn() -> i64 error[R]) -> i64 error[R]:\n    return try f()\n\ndef direct() -> i64 error[Peer::Fault]:\n    return try get()\n\ndef wrapped() -> i64 error[Peer::Fault]:\n    return wrap(get)\n\ndef main() -> i64:\n    return 0\n'

# FIRES: a genuine family mismatch must survive the tail rule -- two DIFFERENT sets whose
# module prefix is the same, which is exactly what reading the prefix used to conflate.
check_case qualified_real_mismatch $'module Store:\n    public:\n        error ReadError:\n            Missing\n\n        error WriteError:\n            Denied\n\n        def load(n: i64) -> void error[Store::ReadError]:\n            raise Store::ReadError.Missing if n > 10\n\ndef save(n: i64) -> void error[Store::WriteError]:\n    try Store::load(n)\n\ndef main() -> i64:\n    return 0\n'
check_case bare_real_mismatch $'error ReadError:\n    Missing\n\nerror WriteError:\n    Denied\n\ndef load(n: i64) -> void error[ReadError]:\n    raise ReadError.Missing if n > 10\n\ndef save(n: i64) -> void error[WriteError]:\n    try load(n)\n\ndef main() -> i64:\n    return 0\n'

# FIRES: the removed `error[Set.*]` wildcard sits after the whole PATH, not after the
# first segment, so the qualified spelling must be rejected exactly as the bare one is.
check_case wildcard_qualified $'module Backend:\n    public:\n        error SceneError:\n            Capacity\n\n        def go(n: i64) -> void error[Backend::SceneError.*]:\n            raise Backend::SceneError.Capacity if n > 10\n\ndef main() -> i64:\n    return 0\n'
check_case wildcard_bare $'error SceneError:\n    Capacity\n\ndef go(n: i64) -> void error[SceneError.*]:\n    raise SceneError.Capacity if n > 10\n\ndef main() -> i64:\n    return 0\n'

# The protocol error-set scan, both ways. stage0 names the offending VARIANT and stage1 the
# family, so only presence and line are compared here; the wording is diagnostics_diff's job.
check_case protocol_qualified_impl $'module Backend:\n    public:\n        error SceneError:\n            Capacity\n\n        protocol Sink:\n            def push(n: i64) -> void error[SceneError]\n\n        struct Log:\n            tag: i64\n\n        impl Sink for Log:\n            def push(n: i64) -> void error[Backend::SceneError]:\n                raise Backend::SceneError.Capacity if n > 10\n\ndef main() -> i64:\n    return 0\n'
check_case protocol_extra_family $'module Backend:\n    public:\n        error SceneError:\n            Capacity\n\n        error OtherError:\n            Nope\n\n        protocol Sink:\n            def push(n: i64) -> void error[Backend::SceneError]\n\n        struct Log:\n            tag: i64\n\n        impl Sink for Log:\n            def push(n: i64) -> void error[Backend::OtherError]:\n                raise Backend::OtherError.Nope if n > 10\n\ndef main() -> i64:\n    return 0\n'
check_case protocol_conforming $'module Backend:\n    public:\n        error SceneError:\n            Capacity\n\n        protocol Sink:\n            def push(n: i64) -> void error[Backend::SceneError]\n\n        struct Log:\n            tag: i64\n\n        impl Sink for Log:\n            def push(n: i64) -> void error[Backend::SceneError]:\n                raise Backend::SceneError.Capacity if n > 10\n\ndef main() -> i64:\n    return 0\n'
check_case duplicate_protocol_method_error_sets $'error FirstError:\n    First\n\nerror SecondError:\n    Second\n\nprotocol FirstProtocol:\n    def push(n: i64) -> i64 error[FirstError]\n\nprotocol SecondProtocol:\n    def push(n: i64) -> i64 error[SecondError]\n\nstruct Log:\n    tag: i64\n\nimpl FirstProtocol for Log:\n    def push(n: i64) -> i64 error[SecondError]:\n        return n\n\ndef main() -> i64:\n    return 0\n'
duplicate_protocol_report="$("$RPT" < "$WORK/duplicate_protocol_method_error_sets.elisa")"
if ! grep -q 'impl method "push" for interface "FirstProtocol" raises error `SecondError` not declared in the protocol' <<< "$duplicate_protocol_report"; then
    failed=$((failed + 1))
    printf 'qualified-error-set missing expected duplicate-protocol diagnostic\n' >&2
fi

offset_zero_impl_fixture="$REPO_ROOT/test/repro/error_handling/error_union_resolution/impl_error_set_offset_identity.elisa"
# Stage0 prints the physical line for this standalone file. The reporter uses
# the directive's logical line, which also belongs to the offset-zero function.
offset_zero_physical_line="$(awk '/^#line 1 / { print NR + 1; exit }' "$offset_zero_impl_fixture")"
check_case impl_error_set_offset_identity "$(cat "$offset_zero_impl_fixture")" "$offset_zero_physical_line" 1
offset_zero_impl_report="$("$RPT" < "$offset_zero_impl_fixture")"
offset_zero_impl_message='impl method "push" for interface "Sink" raises error `Extra` not declared in the protocol'
offset_zero_impl_count="$(grep -Fc "$offset_zero_impl_message" <<< "$offset_zero_impl_report" || true)"
if [[ "$offset_zero_impl_count" != "1" ]] || ! grep -Fq "  L1 $offset_zero_impl_message" <<< "$offset_zero_impl_report"; then
    failed=$((failed + 1))
    printf 'qualified-error-set expected one extra-family diagnostic on the same-#line impl method\n' >&2
fi

check_case protocol_same_leaf_different_modules $'module First:\n    public:\n        error Fault:\n            FirstOnly\n\nmodule Second:\n    public:\n        error Fault:\n            SecondOnly\n\nprotocol FirstSink:\n    def push(callback: fn() -> i64 error[Second::Fault]) -> i64 error[First::Fault]\n\nstruct Log:\n    tag: i64\n\nimpl FirstSink for Log:\n    def push(callback: fn() -> i64 error[Second::Fault]) -> i64 error[Second::Fault]:\n        return 0\n\ndef main() -> i64:\n    return 0\n'
same_leaf_protocol_report="$("$RPT" < "$WORK/protocol_same_leaf_different_modules.elisa")"
if ! grep -q 'impl method "push" for interface "FirstSink" raises error `Fault` not declared in the protocol' <<< "$same_leaf_protocol_report"; then
    failed=$((failed + 1))
    printf 'qualified-error-set missing expected same-leaf protocol module diagnostic\n' >&2
fi

check_case protocol_subset_narrow_impl $'error Fault:\n    Bad\n    Other\n\nprotocol Sink:\n    def push(n: i64) -> i64 error[Fault{Bad}]\n\nstruct Log:\n    tag: i64\n\nimpl Sink for Log:\n    def push(n: i64) -> i64 error[Fault{Bad}]:\n        return n\n\ndef main() -> i64:\n    return 0\n'
check_stage1_impl_subset_extra protocol_subset_widened_impl $'error Fault:\n    Bad\n    Other\n\nprotocol Sink:\n    def push(n: i64) -> i64 error[Fault{Bad}]\n\nstruct Log:\n    tag: i64\n\nimpl Sink for Log:\n    def push(n: i64) -> i64 error[Fault{Bad, Other}]:\n        return n\n\ndef main() -> i64:\n    return 0\n' 12
check_stage1_impl_subset_extra protocol_subset_unrestricted_impl $'error Fault:\n    Bad\n    Other\n\nprotocol Sink:\n    def push(n: i64) -> i64 error[Fault{Bad}]\n\nstruct Log:\n    tag: i64\n\nimpl Sink for Log:\n    def push(n: i64) -> i64 error[Fault]:\n        return n\n\ndef main() -> i64:\n    return 0\n' 12
check_case protocol_dot_subset_widened_impl $'module First:\n    public:\n        error Fault:\n            Expected\n            Other\n\nprotocol ReaderProtocol:\n    def read() -> i64 error[First::Fault.Expected]\n\nstruct Reader:\n    tag: i64\n\nimpl ReaderProtocol for Reader:\n    def read() -> i64 error[First::Fault.Other]:\n        raise First::Fault.Other\n\ndef main() -> i64:\n    return 0\n'

if [ "$failed" -ne 0 ]; then
    printf 'qualified-error-set smoke FAILED: %d/%d cases disagree\n' "$failed" "$checked" >&2
    exit 1
fi
printf 'qualified-error-set smoke OK: %d/%d cases agree with stage0\n' "$checked" "$checked"
