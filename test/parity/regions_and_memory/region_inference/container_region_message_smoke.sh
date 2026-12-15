#!/usr/bin/env bash
# The container-region diagnostic family ("darray/dict/set literal has no region to allocate in").
#
# Two regressions are pinned here:
#
#  1. POSITION. dict and set literals were checked in the ANALYZER (positioned, with a column
#     span); darray literals were not, so the only thing that caught them was the backend's
#     emitListLitExpr -- a bare fmt.Errorf with NO file, line or column. The most common
#     container in the language had the worst diagnostic in the family.
#  2. WORDING. The shared text was "requires an active in <arena>: scope", naming a largely
#     deprecated construct and saying nothing about the fix. A container's region is inferred
#     from its DESTINATION, so the message now says so.
#
# Also asserts the four destinations that DO supply a region still compile, so the new analyzer
# check cannot start rejecting valid code.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fail() { echo "container-region-message smoke FAIL: $1" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

printf 'def take(xs: darray[i64]) -> i64:\n    return xs.count.i64()\n\ndef main() -> i64 can[Memory.Allocate, Abort.Panic]:\n    return take([1, 2, 3])\n' > "$work/lit_darray.elisa"
printf 'def take(d: dict[cstr, i64]) -> i64:\n    return 0\n\ndef main() -> i64 can[Memory.Allocate, Abort.Panic]:\n    return take({"a": 1})\n' > "$work/lit_dict.elisa"
printf 'def take(s: set[i64]) -> i64:\n    return 0\n\ndef main() -> i64 can[Memory.Allocate, Abort.Panic]:\n    return take({1, 2})\n' > "$work/lit_set.elisa"

for kind in darray dict set; do
  out=$( cd "$work" && "$ELISACORE_BIN" -emit llvm -o /dev/null "lit_$kind.elisa" 2>&1 )
  # 1. POSITIONED: FILE:LINE:COLSTART-COLEND, not a bare "error:".
  # stage0 prints the path it RESOLVED, which is absolute here; assert the FILE:LINE:COL-COL
  # shape rather than anchoring at the start of the line.
  grep -qE "lit_$kind\.elisa:[0-9]+:[0-9]+-[0-9]+: $kind literal has no region" <<< "$out" \
    || fail "$kind literal diagnostic is not positioned: $out"
  # 2. WORDED with the fix, and free of the deprecated construct.
  grep -Fq "it takes one from its destination" <<< "$out" || fail "$kind literal message lost its guidance: $out"
  grep -Fq "in <arena>" <<< "$out" && fail "$kind literal message still names the deprecated in <arena>: scope: $out"
done

# 2b. The same obligation must survive value-expression nesting. A checker that only visits
# statement-level calls silently misses both branches of this conditional.
printf 'def take(xs: darray[i64]) -> void:\n    pass\n\ndef main() -> i64:\n    value: i64 = (take([1]) if true else take([2]))\n    return value\n' > "$work/lit_nested.elisa"
nested_out=$(cat "$work/lit_nested.elisa" | "$RPT")
nested_count=$(grep -c "darray literal has no region to allocate in" <<< "$nested_out" || true)
[ "$nested_count" -eq 2 ] || fail "nested conditional calls lost container-region diagnostics: $nested_out"

# 2c. A typed destination supplies the region to both arms. Check this even
# without another allocating local or an enclosing explicit region.
printf 'def p_alone(c: bool) -> i64 can[Memory.Allocate, Abort.Panic]:\n    xs: darray[i64] = [1, 2] if c else [3, 4]\n    return xs.count.i64()\n' > "$work/wrap_none.elisa"
printf 'def p_wrapped(c: bool) -> i64 can[Memory.Allocate, Abort.Panic]:\n    acc: mutable darray[i64] = []\n    xs: darray[i64] = [1, 2] if c else [3, 4]\n    return xs.count.i64() + acc.count.i64()\n' > "$work/wrap_literal_local.elisa"
printf 'def p_scalar_call(v: i64) -> i64:\n    return v + 1\n\ndef p_still_flagged(c: bool) -> i64 can[Memory.Allocate, Abort.Panic]:\n    n: i64 = p_scalar_call(1)\n    xs: darray[i64] = [1, 2] if c else [3, 4]\n    return xs.count.i64() + n\n' > "$work/wrap_scalar_call.elisa"
printf 'def p_region_block(c: bool) -> i64 can[Memory.Allocate, Abort.Panic]:\n    region scratch(4096):\n        xs: darray[i64] = [1, 2] if c else [3, 4]\n        return xs.count.i64()\n    return 0\n' > "$work/wrap_region_block.elisa"

# file                  expected "darray literal has no region" count
for wrap_name in wrap_none wrap_literal_local wrap_scalar_call wrap_region_block; do
  s0_out=$( cd "$work" && "$ELISACORE_BIN" -emit llvm -o /dev/null "$wrap_name.elisa" 2>&1 )
  s0_got=$(grep -c "darray literal has no region to allocate in" <<< "$s0_out" || true)
  s1_out=$(cat "$work/$wrap_name.elisa" | "$RPT")
  s1_got=$(grep -c "darray literal has no region to allocate in" <<< "$s1_out" || true)
  [ "$s0_got" -eq 0 ] || fail "$wrap_name: stage0 reported container-region diagnostics: $s0_out"
  [ "$s1_got" -eq 0 ] || fail "$wrap_name: stage1 reported container-region diagnostics: $s1_out"
done

# 3. Every destination that DOES supply a region must still compile.
printf 'def main() -> i64 can[Memory.Allocate, Abort.Panic]:\n    xs: darray[i64] = [1, 2, 3]\n    return xs.count.i64()\n' > "$work/ok_local.elisa"
printf 'def mk() -> darray[i64]:\n    can Memory.Allocate, Abort.Panic:\n        return [1, 2, 3]\n\ndef main() -> i64 can[Memory.Allocate, Abort.Panic]:\n    return mk().count.i64()\n' > "$work/ok_return.elisa"
printf 'struct S:\n    xs: darray[i64]\n\ndef main() -> i64 can[Memory.Allocate, Abort.Panic]:\n    s: S = S{xs: [1, 2, 3]}\n    return s.xs.count.i64()\n' > "$work/ok_field.elisa"
for ok in ok_local ok_return ok_field; do
  ( cd "$work" && "$ELISACORE_BIN" -emit llvm -o /dev/null "$ok.elisa" >/dev/null 2>&1 ) \
    || fail "$ok no longer compiles; the region check is rejecting a valid destination"
done

# Verify actual native emission for block tails, including the original controls.
stage1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
for variant in pos neg; do
  fixture="$REPO_ROOT/test/fixtures/diagnostics/regions/region_blocks_and_qualifiers/container_literal_block_tail.$variant.elisa"
  "$ELISACORE_BIN" -emit obj -o "$work/block-s0.o" "$fixture" || fail "stage0 could not lower block tails ($variant)"
  "$stage1" -emit obj -o "$work/block-s1.o" "$fixture" || fail "stage1 could not lower block tails ($variant)"
done

# 3b. A callee named by a module path supplies no region either. Stage1 once checked only plain
# callee names, so `Packed::width([...])` passed the checker and the backend declined it.
module_call="$REPO_ROOT/test/repro/regions_and_arenas/region_blocks_and_growth/module_call_container_literal.neg.elisa"
if "$stage1" -emit obj -o "$work/module-call.o" "$module_call" >"$work/module-call.log" 2>&1; then
  fail "stage1 compiled a darray literal passed to a module-path callee: $(cat "$work/module-call.log")"
fi
grep -qE "module_call_container_literal\.neg\.elisa:20:[0-9]+-[0-9]+: darray literal has no region to allocate in" "$work/module-call.log" \
  || fail "a darray literal passed to a module-path callee lost its diagnostic: $(cat "$work/module-call.log")"
grep -Fq "backend declined" "$work/module-call.log" && fail "the backend, not the checker, rejected the module-path call: $(cat "$work/module-call.log")"

# 4. No user-facing "in <arena>: scope" text survives anywhere in stage0's sources, and stage1
#    prints stage0's growth messages word for word and at the same columns.
# Count only CODE lines: diagnostic_messages.go documents the wording it replaced, in a
# comment, and that reference should survive.
core_hits=$(grep -rn 'requires an active in <arena>: scope' --include='*.go' "$ELISA_CORE/compiler/src" 2>/dev/null \
  | grep -v '_test.go' \
  | sed 's/^[^:]*:[0-9]*://' \
  | grep -vc '^[[:space:]]*//' || true)
[ "$core_hits" -eq 0 ] || fail "$core_hits stage0 sites still emit the deprecated in <arena>: scope wording"
growth_fixture="$REPO_ROOT/test/fixtures/diagnostics/regions/growth_inside_regions/by_value_growth_region.pos.elisa"
growth_lines() { grep -oE '[0-9]+:[0-9]+-[0-9]+: (darray|dict|set) [a-z_]+ has no region to grow into; .*' | sort; }
stage0_growth="$("$ELISACORE_BIN" -emit semantic "$growth_fixture" 2>&1 | growth_lines)"
stage1_growth="$("$stage1" -emit check "$growth_fixture" 2>&1 | growth_lines)"
[ -n "$stage0_growth" ] || fail "stage0 no longer refuses growing a by-value container"
[ "$stage1_growth" = "$stage0_growth" ] \
  || fail "stage1's DarrayPushArenaRequired text has drifted from stage0's NoGrowthRegionMessage: $stage1_growth"

echo "container-region-message smoke OK: darray/dict/set literals positioned + actionable, module-path callees checked, 3 valid destinations compile, 0 deprecated-wording sites, stage1 text in sync"
