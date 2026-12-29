#!/usr/bin/env bash
# Integer literals and sized integers: a literal that its place cannot hold is refused with its
# position and value, never cut to its low bits, whether the program is checked or compiled.
# Literals that fit, masks and written conversions compile and give the right answer.
#
# Usage: test/parity/semantic_analysis/branch_checks/literal_width_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler. With ELISACORE_BIN set, Stage0 must answer the
#   same, where it is recent enough to judge literal operands.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/semantic/literal_width"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-literals.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "FAIL $1" >&2; exit 1; }

# The refusals in the report $1 as POSITION VALUE TYPE.
refusals() {
  sed -nE 's/^.*refused\.elisa:([0-9:-]+): .*integer literal (-?[0-9a-fA-Fx]+) does not fit in (.+)$/\1 \2 \3/p' "$1" | sort
}

# Each refused literal as LINE VALUE: what the fixture says, then what the compiler says.
for fixture in wide_refused refused; do
  awk '/# cut -?[0-9a-fA-Fx]+$/ { print NR, $NF }' "$FIXTURES/$fixture.elisa" | sort >"$WORK/$fixture.expected.txt"
  [[ -s "$WORK/$fixture.expected.txt" ]] || fail "$fixture.elisa marks no literal"
  for mode in check header obj; do
    output=()
    [[ "$mode" != obj ]] || output=(-o "$WORK/refused.o")
    status=0
    "$STAGE1" -emit "$mode" ${output[@]+"${output[@]}"} "$FIXTURES/$fixture.elisa" >"$WORK/$mode.txt" 2>&1 || status=$?
    [[ "$status" -eq 1 ]] || fail "$fixture.elisa: -emit $mode ended with $status instead of 1"
    refusals "$WORK/$mode.txt" | sed -E 's/^([0-9]+)[^ ]* ([^ ]+) .*/\1 \2/' | sort >"$WORK/actual.txt"
    diff "$WORK/$fixture.expected.txt" "$WORK/actual.txt" >&2 || fail "$fixture.elisa: -emit $mode refuses other literals than those marked"
  done
  [[ ! -e "$WORK/refused.o" ]] || fail "$fixture.elisa: an object was written"
done

if [[ -n "${ELISACORE_BIN:-}" ]]; then
  "$ELISACORE_BIN" -emit semantic "$FIXTURES/refused.elisa" >"$WORK/stage0.txt" 2>&1 && fail "refused.elisa: Stage0 accepts it"
  if ! grep -q 'integer literal 8589934591 does not fit' "$WORK/stage0.txt"; then
    echo "note: this Stage0 does not judge literal operands, so its answers are not compared"
  else
    diff <(refusals "$WORK/stage0.txt") <(refusals "$WORK/check.txt") >&2 || fail "refused.elisa: Stage0 answers differently"
  fi
  "$ELISACORE_BIN" -emit semantic "$FIXTURES/accepted.elisa" >"$WORK/stage0.txt" 2>&1 || true
  ! grep -E ': integer literal .* does not fit' "$WORK/stage0.txt" >&2 || fail "accepted.elisa: Stage0 refuses a literal"
fi

for level in O0 O2; do
  "$STAGE1" -emit exe "-$level" -o "$WORK/accepted" "$FIXTURES/accepted.elisa" >"$WORK/out.txt" 2>&1 ||
    fail "accepted.elisa: not built at $level: $(head -1 "$WORK/out.txt")"
  status=0
  "$WORK/accepted" || status=$?
  [[ "$status" -eq 0 ]] || fail "accepted.elisa: wrong result at $level: $status"
done
echo "literal width smoke OK: $(cat "$WORK"/*.expected.txt | wc -l | tr -d ' ') literals refused, the rest right at -O0 and -O2"
