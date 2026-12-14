#!/usr/bin/env bash
# Manual region declarations bind a region for following statements; backing
# strategies and explicit @region annotations parse without fabricating blocks.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
python3 "$REPO_ROOT/test/proofs/semantic_regions/region_annotations_and_owners/check_region_annotation_generic_owner_identity.py"
python3 "$REPO_ROOT/test/proofs/parser/marker_owner_identity/check_function_param_region_owner_identity.py"
python3 "$REPO_ROOT/test/proofs/semantic_regions/region_annotations_and_owners/check_region_binding_owner_identity.py"
python3 "$REPO_ROOT/test/proofs/semantic_regions/region_annotations_and_owners/check_region_return_owner_offset_identity.py"
python3 "$REPO_ROOT/test/proofs/semantic_regions/escape_stack_and_identity/check_region_escape_param_owner_identity.py"
python3 "$REPO_ROOT/test/proofs/semantic_regions/region_annotations_and_owners/check_region_strategy_owner_identity.py"

fail() { echo "region-scope smoke FAIL: $1" >&2; exit 1; }
clean() {
    local out
    out="$(printf '%s' "$1" | "$RPT")"
    grep -q '^P 0$' <<< "$out" || fail "parse error: $out"
    grep -q '^D 0$' <<< "$out" || fail "semantic diagnostic: $out"
}

clean $'def f(seed: i32) -> i32:\n    region scratch(1024)\n    value: i32& @scratch = new[scratch] seed + 1\n    result: i32 = value[0]\n    destroy scratch\n    return result\n'
# A line containing `new[r]` does not make the line's declared binding region-owned when the
# allocation is consumed as a call argument and the call returns a scalar.
clean $'def read(value: i64&) -> i64:\n    return value\n\ndef f() -> i64 can[Memory.Allocate, Abort.Panic]:\n    region r(1024):\n        result: i64 = read(new[r] 7)\n        return result\n'
out=$(printf '%s' $'def identity(value: i64&) -> i64&:\n    return value\n\ndef bad() -> i64&:\n    region r(1024):\n        return identity(new[r] 7)\n' | "$RPT")
grep -q 'cannot return reference: region dependency facts include local region "r"' <<< "$out" || fail "reference-returning call did not retain new[r] lifetime dependency: $out"
out=$(printf '%s' $'def identity(value: i64&) -> i64&:\n    return value\n\ndef bad() -> i64&:\n    region r(1024):\n        result: i64& = identity(new[r] 7)\n        return result\n' | "$RPT")
grep -q 'cannot return reference: region dependency facts include local region "r"' <<< "$out" || fail "reference-returning binding did not retain new[r] lifetime dependency: $out"
clean $'def f() -> void:\n    region a(1024) using reserve_commit\n    region b(1024) using fixed\n    region c(1024) using chained\n    region d(1024) using scratch\n    destroy a\n    destroy b\n    destroy c\n    destroy d\n'
out=$(printf 'def f() -> void:\n    region a(1024) using bogus\n    destroy a\n' | "$RPT")
grep -q 'unknown region backing "bogus"' <<< "$out" || fail "unknown backing strategy was not flagged: $out"
region_strategy_owner_out=$(cat "$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_strategy_owner_line_zero.elisa" | "$RPT")
first_strategy_count=$(grep -Fc 'unknown region backing "bogus_first"' <<< "$region_strategy_owner_out" || true)
last_strategy_count=$(grep -Fc 'unknown region backing "bogus_last"' <<< "$region_strategy_owner_out" || true)
known_strategy_count=$(grep -Fc 'unknown region backing "fixed"' <<< "$region_strategy_owner_out" || true)
if [[ "$first_strategy_count" -ne 1 || "$last_strategy_count" -ne 1 || "$known_strategy_count" -ne 0 ]]; then
    fail "same-line region strategy rows did not stay with their owning statements: $region_strategy_owner_out"
fi
clean $'def id[T, @r](value: T& @r) -> T& @r:\n    return value\n'
clean "$(cat "$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_binding_owner_line0.elisa")"
clean "$(cat "$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_local_shadow_owner_offset.elisa")"
clean "$(cat "$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_return_owner_offset.elisa")"
# The fixture intentionally grows a by-value container and names an internal Arena;
# both produce warnings. Continue to reject every error, including region diagnostics.
param_owner_out="$( { printf '# severity\n'; cat "$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_escape_param_owner_line_zero.elisa"; } | "$RPT")"
grep -q '^P 0$' <<< "$param_owner_out" || fail "parameter-owner fixture has a parse error: $param_owner_out"
if grep -q '^S 1$' <<< "$param_owner_out"; then
    fail "parameter-owner fixture has a semantic error: $param_owner_out"
fi
local_view_owner_out="$(cat "$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/local_view_return_region_owner_offset.elisa" | "$RPT")"
# The container lives in the `region scratch:` block, so Elisa-core names that region.
grep -q 'value allocated in region "scratch" escapes via return' <<< "$local_view_owner_out" || fail "same-line sibling function supplied a caller-region return annotation: $local_view_owner_out"

out=$(printf 'def f() -> void:\n    value: i32&? @missing = null\n' | "$RPT")
grep -q 'unknown region qualifier "missing"' <<< "$out" || fail "unknown local region qualifier was not flagged: $out"

# A generic declaration on a reused logical line does not give a nongeneric struct
# region parameters. The field's qualifier must still be rejected.
line_zero_owner_out=$(printf '#line 0 generic_owner.elisa\ndef phantom[T]() -> void:\n    pass\n#line 0 plain_struct.elisa\nstruct Plain:\n    values: darray[i64] @missing\n' | "$RPT")
grep -q 'unknown region qualifier "missing"' <<< "$line_zero_owner_out" || fail "same-line generic function suppressed a plain struct's unknown region qualifier: $line_zero_owner_out"

# Arena& locals and `region NAME:` binders introduce names only within their lexical blocks. The
# regression uses a later function, a sibling block, and a sibling after a closed region. Stage0
# rejects the first two but currently accepts the last nested-block case; Stage1 must reject all
# three under lexical-scope semantics. A live same-block Arena& control remains accepted.
ARENA_OWNER_SCOPE_BAD="$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_arena_owner_scope_leak.elisa"
ARENA_OWNER_SCOPE_LIVE="$REPO_ROOT/test/repro/regions_and_arenas/region_owner_identity/region_arena_owner_scope_live.elisa"
bad_stage0_rc=0
bad_stage0_out="$("$ELISACORE_BIN" -emit semantic "$ARENA_OWNER_SCOPE_BAD" 2>&1)" || bad_stage0_rc=$?
[[ "$bad_stage0_rc" -ne 0 ]] || fail "stage0 accepted Arena& region names after their lexical scope ended"
bad_unknown_count="$(grep -Fc 'unknown region qualifier "alloc"' <<< "$bad_stage0_out" || true)"
[[ "$bad_unknown_count" -eq 2 ]] || fail "stage0's established region-owner baseline changed unexpectedly: $bad_stage0_out"
bad_stage1_out="$(cat "$ARENA_OWNER_SCOPE_BAD" | "$RPT")"
grep -q 'unknown region qualifier "alloc"' <<< "$bad_stage1_out" || fail "stage1 accepted an Arena& region name after its lexical scope ended: $bad_stage1_out"
[[ "$(grep -Fc 'unknown region qualifier "alloc"' <<< "$bad_stage1_out")" -eq 2 ]] || fail "stage1 did not reject both out-of-scope Arena& region uses: $bad_stage1_out"
grep -q 'unknown region qualifier "inner"' <<< "$bad_stage1_out" || fail "stage1 accepted a region block name on its dedent sibling line: $bad_stage1_out"
live_stage0_rc=0
"$ELISACORE_BIN" -emit semantic "$ARENA_OWNER_SCOPE_LIVE" >/dev/null 2>&1 || live_stage0_rc=$?
[[ "$live_stage0_rc" -eq 0 ]] || fail "stage0 rejected an Arena& region use within its lexical scope"
clean "$(cat "$ARENA_OWNER_SCOPE_LIVE")"

out=$(printf 'def f() -> void:\n    region left(64)\n    region right(64)\n    value: i32& @left = new[left] 1\n    other: i32& @right = value\n' | "$RPT")
grep -q 'variable "other" expects i32& @right, got i32& @left' <<< "$out" || fail "mismatched local regions were not flagged: $out"
clean $'def f() -> void:\n    region same(64)\n    value: i32& @same = new[same] 1\n    alias: i32& @same = value\n'

out=$(printf 'def bad() -> i32&:\n    region scratch(64)\n    value: i32& = new[scratch] 1\n    return value\n' | "$RPT")
grep -q 'cannot return reference: region dependency facts include local region "scratch"' <<< "$out" || fail "local-region return escape was not flagged: $out"
out=$(printf 'def bad() -> i32&:\n    region scratch(64)\n    value: i32& = new[scratch] 1\n    return value.cast[i32&]\n' | "$RPT")
grep -q 'cannot return reference: region dependency facts include local region "scratch"' <<< "$out" || fail "cast local-region return escape was not flagged: $out"
clean $'def id[T, @r](value: T& @r) -> T& @r:\n    alias: T& @r = value\n    return alias\n'

out="$(printf '%s' $'def f() -> void:\n    destroy missing\n' | "$RPT")"
grep -q "undefined identifier \"missing\"" <<< "$out" || fail "destroy of unknown region was not resolved: $out"

# A `@r` on a type with no region of its own, checked against stage0 line for line. stage0
# rejects it in resolveType with one of two sentences -- a fixed array is a builtin that
# "cannot carry a region", a scalar or declared struct/enum/alias is a named value that does not
# "carry an independent region" -- and then drops the region, so the value depends on nothing
# and a later `destroy` does not invalidate it. A generic parameter `T @r` resolves on another
# path and is accepted outright.
#
# stage1 once gave every one of these the named-value sentence, reported the rejected region
# again as a destroy-then-use or `cannot return reference` error, rejected `T @r`, and said
# nothing about a fixed array as a return type or in a struct that declares region params.
WORK_ROOT="$REPO_ROOT/build/region-scope-smoke"
mkdir -p "$WORK_ROOT"
WORK="$(mktemp -d "$WORK_ROOT/case.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
CARRY='applies to containers, references, and region-parameterized types;'
NAMED='is only valid on a function return type; named values do not carry an independent region'
carrierless=0
while IFS='|' read -r name body want; do
    printf '%b\n' "$body" > "$WORK/$name.elisa"
    want="${want//\$CARRY/$CARRY}"
    want="${want//\$NAMED/$NAMED}"
    want="$(printf '%s' "${want//@@/$'\n'}" | sort)"
    # stage0 exits 1 exactly when it rejects. On success `-emit semantic` prints its semantic
    # dump, whose lines carry the same `PATH:LINE:` prefix, so only a rejection is read.
    s0_rc=0
    s0_out="$("$ELISACORE_BIN" -emit semantic "$WORK/$name.elisa" 2>&1)" || s0_rc=$?
    s0=""
    [ "$s0_rc" -eq 0 ] || s0="$(grep -F "$WORK/$name.elisa:" <<< "$s0_out" | sed -E 's#^.*\.elisa:([0-9]+):[^ ]* #\1 #' | sort || true)"
    s1="$("$RPT" < "$WORK/$name.elisa" | sed -nE 's/^  L([0-9]+) /\1 /p' | sort || true)"
    [ "$s0" = "$want" ] || fail "$name: stage0 (the ORACLE) disagrees with the case:"$'\n'"$s0"$'\n'"expected:"$'\n'"$want"
    [ "$s1" = "$s0" ] || fail "$name: stage1 disagrees with stage0:"$'\n'"stage1:"$'\n'"$s1"$'\n'"stage0:"$'\n'"$s0"
    carrierless=$((carrierless + 1))
done <<'EOF'
local_array|def f() -> i64:\n    region r(64)\n    xs: array[i64, 4] @r = zeroed\n    destroy r\n    return xs[0]|3 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
local_array_unspaced|def f() -> i64:\n    region r(64)\n    xs: array[i64,4] @r = zeroed\n    destroy r\n    return 0|3 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
local_array_const_length|const N: i64 = 4\n\ndef f() -> i64:\n    region r(64)\n    xs: array[i64, N] @r = zeroed\n    destroy r\n    return 0|5 region annotation `@r` $CARRY array[i64, N] cannot carry a region
local_array_nested|def f() -> i64:\n    region r(64)\n    xs: array[array[i64, 2], 3] @r = zeroed\n    destroy r\n    return 0|3 region annotation `@r` $CARRY array[array[i64, 2], 3] cannot carry a region
local_array_mutable|def f() -> i64:\n    region r(64)\n    xs: mutable array[u8, 16] @r = zeroed\n    destroy r\n    return 0|3 region annotation `@r` $CARRY array[u8, 16] cannot carry a region
local_array_unknown_region|def f() -> i64:\n    xs: array[i64, 4] @r = zeroed\n    return 0|2 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
param_array|def f(xs: array[i64, 4] @r) -> i64:\n    return 0|1 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
return_array|def f[@r]() -> array[i64, 4] @r:\n    return zeroed|1 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
field_array|struct Q:\n    xs: array[i64, 4] @r\n\ndef main() -> i64:\n    return 0|2 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
field_array_region_params|struct Q[@r]:\n    xs: array[i64, 4] @r\n\ndef main() -> i64:\n    return 0|2 region annotation `@r` $CARRY array[i64, 4] cannot carry a region
field_struct_region_params|struct P:\n    a: i64\n\nstruct Q[@r]:\n    p: P @r\n\ndef main() -> i64:\n    return 0|5 region annotation `@r` $NAMED
field_scalar|struct Q[@r]:\n    x: i64 @r\n\ndef main() -> i64:\n    return 0|2 region annotation `@r` $NAMED
local_scalar_returned|def f() -> i64:\n    region r(64)\n    x: i64 @r = 1\n    destroy r\n    return x|3 region annotation `@r` $NAMED
local_struct_used|struct P:\n    a: i64\n\ndef f() -> i64:\n    region r(64)\n    p: P @r = P{a: 1}\n    destroy r\n    return p.a|6 region annotation `@r` $NAMED
local_enum|enum E:\n    A\n    B\n\ndef f() -> i64:\n    region r(64)\n    e: E @r = E.A\n    destroy r\n    return 0|7 region annotation `@r` $NAMED
local_alias|type Id = i64\n\ndef f() -> i64:\n    region r(64)\n    id: Id @r = 1\n    destroy r\n    return 0|5 region annotation `@r` $NAMED
local_unknown_type|def f() -> i64:\n    region r(64)\n    b: Nope @r = zeroed\n    destroy r\n    return 0|3 unknown type "Nope"
local_generic_parameter|def f[T, @r](x: T) -> T:\n    region s(64)\n    y: T @s = x\n    destroy s\n    return y|
param_generic_parameter|def f[T, @r](x: T @r) -> i64:\n    return 0|
field_generic_parameter|struct Box[T, @r]:\n    value: T @r\n\ndef main() -> i64:\n    return 0|
darray_still_depends|def f() -> i64:\n    region r(64)\n    xs: darray[i64] @r = [1]\n    destroy r\n    return xs[0]|5 value "xs" cannot be used: region dependency facts were invalidated by destroy of region "r"
EOF
[ "$carrierless" -eq 21 ] || fail "ran $carrierless of 21 carrier-less annotation cases"

echo "region-scope smoke OK: declarations/strategies/@regions bind; destroy consumes a resolved region; $carrierless carrier-less annotations match stage0"
