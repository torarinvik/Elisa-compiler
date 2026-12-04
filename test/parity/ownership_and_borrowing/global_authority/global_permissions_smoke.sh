#!/usr/bin/env bash
# Compare Stage0 and Stage1 inferred Global rows while keeping accesses and calls under
# explicit local grants. Focused authority tests cover default diagnostic enforcement.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE
STAGE1_BIN="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}"
export STAGE1_BIN RUNTIME_OBJ
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failed=0
ROW_REPORT_OBJ="$WORK/mutable_global_authority_report.o"
ROW_REPORT="$WORK/mutable_global_authority_report"
ROW_REPORT_LD_FLAGS=()
case "$(uname -s)" in
    Linux) ROW_REPORT_LD_FLAGS=(-no-pie) ;;
    Darwin) ROW_REPORT_LD_FLAGS=(-Wl,-undefined,dynamic_lookup) ;;
esac
bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit obj -O2 -permissive \
    -o "$ROW_REPORT_OBJ" "$REPO_ROOT/test/parity/ownership_and_borrowing/global_authority/mutable_global_authority_report.elisa"
clang -O2 "${ROW_REPORT_LD_FLAGS[@]}" "$ROW_REPORT_OBJ" "$RUNTIME_OBJ" "$REPO_ROOT/test/parity/profile_hooks.c" -o "$ROW_REPORT"
# Keep mandatory local Global.Read/Global.Write enforcement in the same fast gate as row inference.
python3 "$REPO_ROOT/test/parity/ownership_and_borrowing/global_authority/mutable_global_grants_smoke.py" "$ROW_REPORT"

stage0_globals() {
    "$ELISACORE_BIN" -emit semantic "$1" \
        | awk '
            /^func / { fn = $2; sub(/^.*\./, "", fn) }
            /fact_snapshot:.*required_effects=\[/ {
                effects = $0
                sub(/^.*required_effects=\[/, "", effects)
                sub(/\].*$/, "", effects)
                count = split(effects, parts, /, */)
                for (i = 1; i <= count; i++)
                    if (parts[i] == "Global.Read" || parts[i] == "Global.Write")
                        print fn " " parts[i]
            }
        ' | sort -u
}

stage1_globals() {
    local src="$WORK/rows-$(basename "$1")"
    { printf '# rows\n# permissive\n'; cat "$1"; } > "$src"
    "$ROW_REPORT" < "$src" \
        | awk '$1 == "R" && $2 != "" && ($3 == "Global.Read" || $3 == "Global.Write") { print $2 " " $3 }' \
        | sort -u
}

expect_agree() {
    local name="$1" s0 s1
    s0="$(stage0_globals "$2")"
    s1="$(stage1_globals "$2")"
    if [ -z "$s0" ]; then
        echo "global permissions smoke FAILED: $name produced no stage0 Global row" >&2
        failed=$((failed + 1))
        return
    fi
    if [ "$s0" != "$s1" ]; then
        printf 'global permissions smoke FAILED: %s\nStage0: %s\nStage1: %s\n' \
            "$name" "${s0//$'\n'/ | }" "${s1//$'\n'/ | }" >&2
        failed=$((failed + 1))
    fi
}

expect_same() {
    local name="$1" s0 s1
    s0="$(stage0_globals "$2")"
    s1="$(stage1_globals "$2")"
    if [ "$s0" != "$s1" ]; then
        printf 'global permissions smoke FAILED: %s\nStage0: %s\nStage1: %s\n' \
            "$name" "${s0//$'\n'/ | }" "${s1//$'\n'/ | }" >&2
        failed=$((failed + 1))
    fi
}

expect_stage1_row() {
    local name="$1" file="$2" expected="$3" rows
    rows="$(stage1_globals "$file")"
    if ! printf '%s\n' "$rows" | grep -F -x -q "$expected"; then
        printf 'global permissions smoke FAILED: %s missing row %s\nRows: %s\n' \
            "$name" "$expected" "${rows//$'\n'/ | }" >&2
        failed=$((failed + 1))
    fi
}

expect_no_stage1_row() {
    local name="$1" file="$2" unexpected="$3" rows
    rows="$(stage1_globals "$file")"
    if printf '%s\n' "$rows" | grep -F -x -q "$unexpected"; then
        printf 'global permissions smoke FAILED: %s unexpectedly has row %s\nRows: %s\n' \
            "$name" "$unexpected" "${rows//$'\n'/ | }" >&2
        failed=$((failed + 1))
    fi
}

# A reversed 256-function call chain checks that Global rows still propagate through
# a deep call graph in both compiler implementations.
printf 'global mutable hot: i32 = 0\n' > "$WORK/deep_global_chain.elisa"
for ((function_index = 0; function_index < 256; function_index++)); do
    printf 'def chain_%d() -> void:\n' "$function_index" >> "$WORK/deep_global_chain.elisa"
    if ((function_index == 255)); then
        printf '    can Global{Read, Write}:\n        hot <- hot + 1\n\n' >> "$WORK/deep_global_chain.elisa"
    else
        printf '    can Global{Read, Write}:\n        chain_%d()\n\n' "$((function_index + 1))" >> "$WORK/deep_global_chain.elisa"
    fi
done
printf 'def main() -> i64:\n    can Global{Read, Write}:\n        chain_0()\n    return 0\n' >> "$WORK/deep_global_chain.elisa"
expect_agree "deep reversed call chain" "$WORK/deep_global_chain.elisa"
expect_stage1_row "deep chain propagates read" "$WORK/deep_global_chain.elisa" "chain_0 Global.Read"
expect_stage1_row "deep chain propagates write" "$WORK/deep_global_chain.elisa" "chain_0 Global.Write"
printf 'PASS deep reversed call chain\n'

# Cycles and fan-in must reach the same least fixed point; this graph checks mutual
# recursion and shared-callee rows in both compiler implementations.
cat > "$WORK/cycle_and_fan_in.elisa" <<'EOF'
global mutable hot: i32 = 0

def main() -> i64:
    can Global{Read, Write}:
        fan_left()
        fan_right()
    return 0

def fan_left() -> void:
    can Global{Read, Write}:
        cycle_left()

def fan_right() -> void:
    can Global{Read, Write}:
        cycle_left()

def cycle_left() -> void:
    can Global{Read, Write}:
        cycle_middle()

def cycle_middle() -> void:
    can Global{Read, Write}:
        cycle_right()

def cycle_right() -> void:
    can Global{Read, Write}:
        cycle_left()
        hot <- hot + 1
EOF
expect_agree "cycle and fan-in propagation" "$WORK/cycle_and_fan_in.elisa"
expect_stage1_row "cycle propagates read" "$WORK/cycle_and_fan_in.elisa" "cycle_left Global.Read"
expect_stage1_row "fan-in propagates write" "$WORK/cycle_and_fan_in.elisa" "main Global.Write"
printf 'PASS cycle and fan-in propagation\n'

# --- agreeing corpus -----------------------------------------------------------------

# A reader needs Global.Read alone, a compound store needs both, a caller inherits what its
# callees need, and a `const` is not a global at all.
cat > "$WORK/reads_writes.elisa" <<'EOF'
global mutable hot: i32 = 0
global cold: i32 = 7
const frozen: i32 = 9

def bump() -> void:
    can Global{Read, Write}:
        hot <- hot + 1

def peek() -> i32:
    return cold

def frozen_peek() -> i32:
    return frozen

def caller() -> i32:
    can Global{Read, Write}:
        bump()
    can Global.Read:
        return peek() + frozen_peek()

def main() -> i64:
    can Global{Read, Write}:
        caller()
    return 0
EOF

# A plain store is Global.Write ALONE; a `can` block discharges the call site locally but
# still surfaces the effect upward, which is why `granted` is still reported to its caller.
cat > "$WORK/store_and_grant.elisa" <<'EOF'
global mutable hot: i32 = 0
global cold: i32 = 7

def store_only() -> void:
    can Global.Write:
        hot <- 1

def granted() -> i32:
    can Global.Read:
        return cold

def user() -> i32:
    can Global.Write:
        store_only()
    can Global.Read:
        return granted()

def main() -> i64:
    can Global{Read, Write}:
        user()
    return 0
EOF

# `trusted` only drops Unsafe tracking. Naming Global.Read or the whole Global family does not
# authorize mutable access or suppress its inferred rows; those accesses need local can grants.
cat > "$WORK/trusted_firewall.elisa" <<'EOF'
global mutable hot: i32 = 0
global cold: i32 = 7

def read_only_trusted() -> void:
    can Global{Read, Write}:
        trusted Global.Read:
            hot <- hot + 1

def whole_family_trusted() -> void:
    can Global{Read, Write}:
        trusted Global:
            hot <- hot + 1

def unrelated_trusted() -> i32:
    trusted Unsafe.Alias:
        return cold

def user() -> i32:
    can Global{Read, Write}:
        read_only_trusted()
        whole_family_trusted()
    return unrelated_trusted()

def main() -> i64:
    can Global{Read, Write}:
        user()
    return 0
EOF

# A store THROUGH a global (`slots[cursor] <- 1`) writes the global at the root and reads the
# one in the subscript; `cursor += 1` reads before it writes.
cat > "$WORK/rooted_store.elisa" <<'EOF'
global mutable slots: array[i32, 4] = [0, 0, 0, 0]
global mutable cursor: i32 = 0

def store_at() -> void:
    can Global{Read, Write}:
        slots[cursor] <- 1

def bump_compound() -> void:
    can Global{Read, Write}:
        cursor += 1

def user() -> void:
    can Global{Read, Write}:
        store_at()
        bump_compound()

def main() -> i64:
    can Global{Read, Write}:
        user()
    return 0
EOF

# Qualification preserves the callee identity, and a call in return position propagates
# the callee's effect through the wrapper.
cat > "$WORK/qualified_return.elisa" <<'EOF'
global mutable hot: i32 = 0

module Boxes:
    public:
        def build() -> i32:
            can Global.Read:
                return hot

def wrapper() -> i32:
    can Global.Read:
        return Boxes::build()

def main() -> i64:
    can Global.Read:
        wrapper()
    return 0
EOF

# Module-qualified mutable globals contribute the same read/write rows as unqualified
# globals. A compound store to the qualified place contributes both axes.
cat > "$WORK/qualified_globals.elisa" <<'EOF'
module Counters:
    public:
        global mutable hits: i32 = 7

def read_hits() -> i32:
    can Global.Read:
        return Counters::hits

def set_hits() -> void:
    can Global.Write:
        Counters::hits <- 8

def bump_hits() -> void:
    can Global{Read, Write}:
        Counters::hits += 1
EOF

# Same-spelled functions in different modules must keep distinct effect-graph nodes.
# The left function writes a mutable global; the right function is pure. In particular,
# a caller of Right::touch must not inherit Left::touch's Global.Write requirement.
cat > "$WORK/same_named_module_functions.elisa" <<'EOF'
module Left:
    public:
        global mutable marker: i32 = 0
        def touch() -> void:
            can Global.Write:
                marker <- 1

module Right:
    public:
        def touch() -> void:
            pass

def call_left() -> void:
    can Global.Write:
        Left::touch()

def call_right() -> void:
    Right::touch()

def main() -> i64:
    can Global.Write:
        call_left()
    call_right()
    return 0
EOF

# Reversing module declaration order must not change which `touch` effect belongs to
# each qualified call.
cat > "$WORK/same_named_module_functions_reversed.elisa" <<'EOF'
module Right:
    public:
        def touch() -> void:
            pass

module Left:
    public:
        global mutable marker: i32 = 0
        def touch() -> void:
            can Global.Write:
                marker <- 1

def call_left() -> void:
    can Global.Write:
        Left::touch()

def call_right() -> void:
    Right::touch()

def main() -> i64:
    can Global.Write:
        call_left()
    call_right()
    return 0
EOF

for case_file in reads_writes store_and_grant trusted_firewall rooted_store qualified_return qualified_globals same_named_module_functions same_named_module_functions_reversed; do
    expect_agree "$case_file" "$WORK/$case_file.elisa"
done
expect_agree "chained and qualified using aliases" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa"
expect_stage1_row "chained module alias resolves its target" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa" "alias_chain_write Global.Write"
expect_stage1_row "qualified alias suffix stays under its target" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa" "qualified_alias_chain_write Global.Write"
expect_stage1_row "chained alias selects the aliased writer" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa" "alias_chain_call Global.Write"
expect_stage1_row "qualified alias suffix selects the aliased writer" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa" "qualified_alias_chain_call Global.Write"
expect_stage1_row "nested alias resolves from its lexical module" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa" "nested_alias_chain_write Global.Write"
expect_stage1_row "nested alias selects the lexical module writer" "$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_authority_using_alias_chain.elisa" "nested_alias_chain_call Global.Write"
expect_stage1_row "qualified module read is inferred" "$WORK/qualified_globals.elisa" "read_hits Global.Read"
expect_stage1_row "qualified simple write is inferred" "$WORK/qualified_globals.elisa" "set_hits Global.Write"
expect_stage1_row "qualified compound write infers read" "$WORK/qualified_globals.elisa" "bump_hits Global.Read"
expect_stage1_row "qualified compound write infers write" "$WORK/qualified_globals.elisa" "bump_hits Global.Write"
printf 'PASS qualified module global reads and writes\n'
expect_stage1_row "same-named qualified writer propagates" "$WORK/same_named_module_functions.elisa" "call_left Global.Write"
expect_no_stage1_row "same-named qualified pure function stays pure" "$WORK/same_named_module_functions.elisa" "call_right Global.Write"
printf 'PASS same-named module function identity\n'
expect_stage1_row "reversed-order qualified writer propagates" "$WORK/same_named_module_functions_reversed.elisa" "call_left Global.Write"
expect_no_stage1_row "reversed-order qualified pure function stays pure" "$WORK/same_named_module_functions_reversed.elisa" "call_right Global.Write"
printf 'PASS reversed same-named module function identity\n'

# Grouped permission clauses retain every member in both signatures and local grants.
# The separate mutable-global authority smoke rejects a one-member Global{Read} grant
# when the operation needs Global.Write.
cat > "$WORK/grouped_signature.elisa" <<'EOF'
global mutable hot: i32 = 0

def bump() -> void can[Global{Read, Write}]:
    can Global{Read, Write}:
        hot += 1

def caller() -> void:
    can Global{Read, Write}:
        bump()

def main() -> i64:
    can Global{Read, Write}:
        caller()
    return 0
EOF
# The exact local grant covers both grouped members, so there is no call-site warning.
# The grouped signature itself is also compiled by the focused effect-handler fixture.
expect_agree "grouped signature and local grant" "$WORK/grouped_signature.elisa"

cat > "$WORK/grouped_member_selective.elisa" <<'EOF'
global mutable hot: i32 = 0

def write_hot() -> void can[Global.Write]:
    can Global.Write:
        hot <- 1

def caller() -> void:
    can Global.Write:
        write_hot()

def main() -> i64:
    can Global.Write:
        caller()
    return 0
EOF
# The function and its caller both retain the member-specific write row.
expect_agree "grouped member remains selective" "$WORK/grouped_member_selective.elisa"
expect_stage1_row "grouped member remains selective" "$WORK/grouped_member_selective.elisa" "caller Global.Write"

# --- former divergences --------------------------------------------------------------

# A parameter named after a global is a parameter, not global storage.
cat > "$WORK/shadowed_param.elisa" <<'EOF'
global mutable hot: i32 = 0

def shadowed(hot: i32) -> i32:
    return hot

def main() -> i64:
    shadowed(1)
    return 0
EOF
expect_same "shadowed parameter" "$WORK/shadowed_param.elisa"

# The bracketed clause spelling must retain its member-selective meaning.
cat > "$WORK/bracketed_trusted.elisa" <<'EOF'
global mutable hot: i32 = 0

def read_only_trusted() -> void:
    can Global{Read, Write}:
        trusted [Global.Read]:
            hot <- hot + 1

def main() -> i64:
    can Global{Read, Write}:
        read_only_trusted()
    return 0
EOF
expect_agree "bracketed trusted clause" "$WORK/bracketed_trusted.elisa"

cat > "$WORK/rows.elisa" <<'EOF'
# rows
# permissive
global mutable hot: i32 = 0
global mutable slots: array[i32, 4] = [0, 0, 0, 0]
global mutable cursor: i32 = 0
global cold: i32 = 7
const frozen: i32 = 9

def reader() -> i32:
    can Global.Read:
        return hot

def writer() -> void:
    can Global.Write:
        hot <- 1

def increment() -> void:
    can Global{Read,Write}:
        hot <- hot + 1

def root_store() -> void:
    can Global{Read,Write}:
        slots[cursor] <- 1
        cursor += 1

def caller() -> i32:
    can Global{Read,Write}:
        writer()
        increment()
        root_store()
    can Global.Read:
        return reader() + cold + frozen

def main() -> i64:
    can Global{Read,Write}:
        caller()
    return 0
EOF

stage0_rows() {
    "$ELISACORE_BIN" -emit semantic "$WORK/rows.elisa" \
        | awk '
            /^func / { fn = $2; sub(/^.*\./, "", fn) }
            /fact_snapshot:.*required_effects=\[/ {
                effects = $0
                sub(/^.*required_effects=\[/, "", effects)
                sub(/\].*$/, "", effects)
                count = split(effects, parts, /, */)
                for (i = 1; i <= count; i++)
                    if (parts[i] == "Global.Read" || parts[i] == "Global.Write")
                        print fn " " parts[i]
            }
        ' | sort -u
}

stage1_rows() {
    "$ROW_REPORT" < "$WORK/rows.elisa" \
        | awk '$1 == "R" && $2 != "" && ($3 == "Global.Read" || $3 == "Global.Write") { print $2 " " $3 }' \
        | sort -u
}

stage0_rows_actual="$(stage0_rows)"
stage1_rows_actual="$(stage1_rows)"
if [ "$stage0_rows_actual" != "$stage1_rows_actual" ]; then
    printf 'global permissions smoke FAILED: inferred rows differ\nStage0:\n%s\nStage1:\n%s\n' \
        "$stage0_rows_actual" "$stage1_rows_actual" >&2
    failed=$((failed + 1))
fi
for expected in \
    'reader Global.Read' \
    'writer Global.Write' \
    'increment Global.Read' \
    'increment Global.Write' \
    'root_store Global.Read' \
    'root_store Global.Write' \
    'caller Global.Read' \
    'caller Global.Write' \
    'main Global.Read' \
    'main Global.Write'; do
    if ! printf '%s\n' "$stage1_rows_actual" | grep -F -x -q "$expected"; then
        echo "global permissions smoke FAILED: missing inferred row '$expected'" >&2
        failed=$((failed + 1))
    fi
done

if [ "$failed" -ne 0 ]; then
    echo "global permissions smoke FAILED: $failed check(s)" >&2
    exit 1
fi
echo "global permissions smoke OK: Stage0/Stage1 rows agree across local grants, propagation, trusted scopes, shadowing, and grouped effects" >&2
