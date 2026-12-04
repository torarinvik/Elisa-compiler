#!/usr/bin/env bash
# An integer given to a struct literal's enum field. stage0 reports
#     struct literal field "boundary" expects Layout.Boundary, got u32
# and stage1 must report the same instead of passing the literal on to a backend
# that can only decline the function.
#
# Two-compiler check: every case runs through both compilers, exit codes must agree,
# and a rejection must carry stage0's message. Controls must compile under both: an
# enum member, an enum-typed value, an integer field beside the enum field, a
# conversion to the enum, and a same-named struct in another module whose field of
# the same name is an integer.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fail() { echo "enum-field-integer smoke FAIL: $1" >&2; exit 1; }

S1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$S1" || exit $?
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

PRE='module Layout:\n    public:\n        const enum Boundary of u32:\n            Open = 0\n            Closed = 1\n\n        struct Plan:\n            boundary: Boundary\n            count: u32\n\nmodule Plain:\n    public:\n        struct Plan:\n            boundary: u32\n\n'
MAIN='\ndef main() -> i64:\n    return 0\n'
rejections=0
controls=0

# case NAME WORDING("-" = must compile under both) BODY
case_() {
  local name="$1" wording="$2" src="$3" s0_out s1_out s0_rc s1_rc
  printf "${PRE}${src}${MAIN}" > "$work/$name.elisa"
  s0_out=$(cd "$work" && "$ELISACORE_BIN" -emit llvm -o /dev/null "$name.elisa" 2>&1); s0_rc=$?
  s1_out=$(cd "$work" && env -u ELISA_STAGE1_RUNTIME_STD "$S1" -emit llvm -o /dev/null "$name.elisa" 2>&1); s1_rc=$?
  [ "$s1_rc" = "$s0_rc" ] || fail "$name: stage1 rc=$s1_rc, stage0 rc=$s0_rc
stage0: $s0_out
stage1: $s1_out"
  if [ "$wording" = "-" ]; then
    [ "$s0_rc" = 0 ] || fail "$name: control rejected by stage0: $s0_out"
    controls=$((controls + 1))
    return 0
  fi
  grep -qF "$wording" <<< "$s0_out" || fail "$name: stage0 no longer says '$wording': $s0_out"
  grep -qF "$wording" <<< "$s1_out" || fail "$name: stage1 lacks '$wording': $s1_out"
  rejections=$((rejections + 1))
}

case_ qualified_parameter 'struct literal field "boundary" expects Layout.Boundary, got u32' \
  'def build(boundary: u32) -> Layout::Plan:\n    Layout::Plan{boundary: boundary, count: 3}\n'
case_ qualified_literal 'struct literal field "boundary" expects Layout.Boundary, got int' \
  'def build() -> Layout::Plan:\n    Layout::Plan{boundary: 1, count: 3}\n'
case_ qualified_conversion 'struct literal field "boundary" expects Layout.Boundary, got u64' \
  'def build(count: u32) -> Layout::Plan:\n    Layout::Plan{boundary: count.u64(), count: 3}\n'
case_ inside_module 'struct literal field "edge" expects Sides.Edge, got u32' \
  'module Sides:\n    public:\n        const enum Edge of u32:\n            Open = 0\n\n        struct Cut:\n            edge: Edge\n\n        def build(edge: u32) -> Cut:\n            Cut{edge: edge}\n'
case_ top_level 'struct literal field "edge" expects Edge, got u32' \
  'const enum Edge of u32:\n    Open = 0\n\nstruct Cut:\n    edge: Edge\n\ndef build(edge: u32) -> Cut:\n    Cut{edge: edge}\n'
case_ nested_path 'struct literal field "edge" expects Outer.Inner.Edge, got u32' \
  'module Outer:\n    public:\n        module Inner:\n            public:\n                const enum Edge of u32:\n                    Open = 0\n\n                struct Cut:\n                    edge: Edge\n\ndef build(edge: u32) -> Outer::Inner::Cut:\n    Outer::Inner::Cut{edge: edge}\n'
case_ relative_path 'struct literal field "edge" expects Outer.Inner.Edge, got u32' \
  'module Outer:\n    public:\n        module Inner:\n            public:\n                const enum Edge of u32:\n                    Open = 0\n\n                struct Cut:\n                    edge: Edge\n\n        def build(edge: u32) -> Inner::Cut:\n            Inner::Cut{edge: edge}\n'
case_ member - \
  'def build() -> Layout::Plan:\n    Layout::Plan{boundary: Layout::Boundary.Closed, count: 3}\n'
case_ enum_value - \
  'def build(boundary: Layout::Boundary, count: u32) -> Layout::Plan:\n    Layout::Plan{boundary: boundary, count: count}\n'
case_ converted - \
  'module Sides:\n    public:\n        const enum Edge of u32:\n            Open = 0\n\n        struct Cut:\n            edge: Edge\n\n        def build(edge: u32) -> Cut:\n            Cut{edge: edge.Edge()}\n'
case_ other_module_integer_field - \
  'def build(boundary: u32) -> Plain::Plan:\n    Plain::Plan{boundary: boundary}\n'

# No finding of this shape across the frontend and the standard library.
t=0
while IFS= read -r f; do
  c=$("$RPT" < "$f" 2>/dev/null | grep -cE 'struct literal field "[^"]+" expects [A-Z][A-Za-z_.]*, got (int|u8|u16|u32|u64|usize|i8|i16|i32|i64|isize)$' || true)
  t=$((t + c))
done < <(find "$REPO_ROOT/src" "$REPO_ROOT/elisacore_std" -name '*.elisa' | grep -v _unused)
[ "$t" -eq 0 ] || fail "$t enum-field-integer false positives across frontend+stdlib"

echo "enum-field-integer smoke OK: $((rejections + controls)) cases agree with stage0 ($rejections rejections, $controls controls), 0 FP across frontend+stdlib"
