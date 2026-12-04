#!/usr/bin/env bash
# docs/123 §5 (the machine arm law): a `machine over` arm body may use a nested `if` only
# when its branch-local transition arrows form a terminal decision tree. A branch arrow
# ends that path; shared suffix statements run only on paths that fall through.
# `match`/`while`/`for` and a postfix guard remain refused.
# `return` and `break` are legal arm exits; `continue` would bypass the arm's decision.
#
# ERROR HANDLING IS NOT BRANCHING and stays legal: `catch`/`try`/`get` are EXPRESSIONS.
# Stage1 models a STATEMENT `catch` as a `Stmt.Match` tagged `__catch_match`, so the law
# asks that annotation rather than the node kind — see machine_over_arm_stmt_illegal.
#
# This gate is a PARITY gate, not a stage1 assertion: every branch-law case is checked
# against stage0 as well, so stage1 can neither under- nor over-refuse relative to the
# oracle. Cases marked stage1-only pin stage1's own AST shapes (Expr.IndexN, Scope roots)
# whose snippets do not type-check under stage0.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fail() { echo "machine-over arm-law smoke FAIL: $1" >&2; exit 1; }

# Keep the scratch file inside the repo: stage0 emits a zero-byte object for a source
# spelled /private/tmp/... and TMPDIR resolves there on macOS.
TMPD="$REPO_ROOT/build/machine_arm_law_smoke.$$"
mkdir -p "$TMPD"
trap 'rm -rf "$TMPD"' EXIT
CASE="$TMPD/case.elisa"

# run_case LABEL legal|illegal|stage1-legal|stage1-illegal  < source
#   legal        both compilers must accept the arm body
#   illegal      both compilers must refuse it (stage0 via a docs/123 §5 sentence)
#   stage1-legal stage1 must accept; stage0 is not consulted
run_case() {
    local label="$1" expect="$2"
    cat > "$CASE"
    local report stage1_clean stage0_diagnostics stage0_law
    report=$("$RPT" < "$CASE")
    stage1_clean=no
    grep -q "^P 0$" <<< "$report" && stage1_clean=yes
    stage0_diagnostics=$("$ELISACORE_BIN" -emit ast "$CASE" 2>&1 >/dev/null)
    stage0_law=0
    [[ -n "$stage0_diagnostics" ]] && stage0_law=1
    case "$expect" in
        legal)
            [[ "$stage1_clean" == yes ]] || fail "$label: stage1 flagged a LEGAL arm body: $report"
            [[ "$stage0_law" -eq 0 ]] || fail "$label: stage0 refuses it, so it is not legal ($stage0_law docs/123 errors)"
            ;;
        illegal)
            [[ "$stage1_clean" == no ]] || fail "$label: stage1 did NOT refuse an ILLEGAL arm body: $report"
            [[ "$stage0_law" -ge 1 ]] || fail "$label: stage0 does not refuse it, so stage1 is now OVER-strict"
            ;;
        stage1-legal)
            [[ "$stage1_clean" == yes ]] || fail "$label: stage1 flagged a legal arm body: $report"
            ;;
        stage1-illegal)
            [[ "$stage1_clean" == no ]] || fail "$label: stage1 did NOT refuse the arm body: $report"
            ;;
        *) fail "bad expectation $expect" ;;
    esac
}

# ---------------------------------------------------------------- legal, both compilers

run_case "straight-line body + transition" legal <<'EOF'
def scan(cursor: mutable i64) -> i64:
    machine over cursor while cursor < 1:
        state Run
        start Run
        Run, _:
            cursor <- cursor + 1
            -> Run
    return cursor
EOF

run_case "nested branch arrows with a shared suffix" legal \
    < "$REPO_ROOT/test/fixtures/state_machines/machine_transition/branch_transitions.elisa"

# A local declared on a terminal arrow path does not flow into the copied suffix and
# therefore keeps its original branch scope.
run_case "terminal branch-local declaration" legal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        state Done
        start Run
        Run, _:
            if total == 0:
                branch_value: i64 = 7
                _ = branch_value
                -> Done
            total <- total + 1
            -> Run
        Done, _:
            break
    return total
EOF

# `return` and `break` are arm EXITS, not escapes (unlike `machine from`, which resolves
# with `done`).
run_case "return and break as arm exits" legal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, 0:
            total <- 1
            -> Run
        Run, 1:
            total <- 2
            break
        Run, _:
            return total
    return total
EOF

# An error union in an arm is fine: `try` propagates without branching.
run_case "try propagates from an arm" legal <<'EOF'
error LoadError:
    Failed

def load(fail: bool) -> i64 error[LoadError]:
    raise LoadError.Failed if fail
    7

def scan(total: mutable i64) -> i64 error[LoadError]:
    machine over total while total < 7:
        state Run
        start Run
        Run, _:
            value: i64 = try load(false)
            total <- total + value
            -> Run
    return total
EOF

# Both `catch` spellings — the expression form and the statement form stage1 models as a
# tagged `Stmt.Match`. Kept as a fixture because it is also a RUNNABLE parity program.
run_case "catch in an arm (expression and statement form)" legal \
    < "$REPO_ROOT/test/fixtures/state_machines/machine_transition/catch_in_arm.elisa"

# In a machine arm, statement-position `catch` is control flow and may use void handlers.
# Keep the nested branch-local transition in this case because it is the concrete shape
# used by output_transport_posix.elisa. Stage0's catch-expression tail rule does not model
# this statement form, so this is deliberately a Stage1-owned acceptance case.
run_case "void statement catch in nested machine branch" stage1-legal <<'EOF'
error LoadError:
    Failed

def load() -> i64 error[LoadError]:
    1

def scan(value: mutable i64) -> i64:
    machine over value while value < 2:
        state Run
        state Done
        start Run
        Run, _:
            if value == 0:
                catch load():
                    loaded:
                        value <- value + loaded
                    LoadError.Failed:
                        value <- value + 1
                -> Run
            else:
                value <- value + 1
                -> Done
        Done, _:
            break
    return value
EOF

# ------------------------------------------------------ valid branch + shared transition

run_case "block if/else followed by the shared transition" legal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, _:
            if total == 0:
                total <- total + 1
            else:
                total <- total + 2
            -> Run
    return total
EOF

# -------------------------------------------------------------- illegal, both compilers

run_case "branch fallthrough without a shared decision" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        state Done
        start Run
        Run, _:
            if total == 0:
                -> Done
        Done, _:
            break
    return total
EOF

run_case "statement after branch-local transition" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        state Done
        start Run
        Run, _:
            if total == 0:
                -> Done
                total <- total + 1
            else:
                -> Run
        Done, _:
            break
    return total
EOF

run_case "unreachable shared transition after complete branch tree" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        state Done
        start Run
        Run, _:
            if total == 0:
                -> Done
            else:
                -> Run
            -> Done
        Done, _:
            break
    return total
EOF

# A local on a live branch could shadow declarations copied from the shared suffix, so the
# continuation subset rejects that shape instead of changing name resolution.
run_case "fallthrough branch declaration conflicts with shared scope" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        state Done
        start Run
        Run, _:
            if total == 0:
                -> Done
            else:
                shared: i64 = 1
                total <- total + shared
            shared: i64 = 2
            total <- total + shared
            -> Run
        Done, _:
            break
    return total
EOF

# Branch arrows inside effect/can wrappers need to retain that wrapper's scope and are
# rejected while continuation lowering only understands nested if statements.
run_case "branch arrow inside effect wrapper" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        state Done
        start Run
        Run, _:
            if total == 0:
                can Memory.Allocate:
                    -> Done
            else:
                -> Run
        Done, _:
            break
    return total
EOF

# A postfix guard desugars to an `if`, but remains refused by the stage1 machine-arm law.
# Stage0 currently accepts this spelling, so this is a stage1-only law assertion.
run_case "postfix guard" stage1-illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, _:
            total <- total + 1 if total == 0
            total <- total + 2 if total == 1
            -> Run
    return total
EOF

run_case "match in arm body" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, _:
            match total:
                0:
                    total <- total + 1
                _:
                    total <- total + 2
            -> Run
    return total
EOF

# A catch annotation on the same logical line must not exempt the ordinary Match node.
run_case "same-line catch does not exempt a match" illegal <<'EOF'
error LoadError:
    Failed

def load() -> i64 error[LoadError]:
    raise LoadError.Failed

#line 100 catch-site.elisa
def unrelated() -> i64:
    catch load():
        value:
            value
        LoadError.Failed:
            0

#line 96 match-site.elisa
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, _:
            match total:
                0:
                    pass
                _:
                    pass
            -> Run
    return total
EOF
same_line_report=$("$RPT" < "$CASE")
grep -q "machine arms cannot branch or loop" <<< "$same_line_report" || fail "same-line ordinary match lacked the arm-law diagnostic: $same_line_report"

run_case "while loop in arm body" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, _:
            while total < 2:
                total <- total + 1
            -> Run
    return total
EOF

run_case "for loop in arm body" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 1:
        state Run
        start Run
        Run, _:
            for item in [1] |total|:
                total <- total + item
            -> Run
    return total
EOF

run_case "continue" illegal <<'EOF'
def scan(total: mutable i64) -> i64:
    machine over total while total < 2:
        state Run
        start Run
        Run, _:
            continue
    return total
EOF

# ------------------------------------------------ stage1-only AST shapes (see header)

# Compound assignment is a straight-line mutation and must go through the same
# driven-resource validation as `<-`, rather than being silently skipped.
run_case "compound assignment target" stage1-legal <<'EOF'
def scan(lexer: mutable Lexer&) -> i64:
    machine over lexer.current_char() while not lexer.is_end():
        state Run
        start Run
        Run, .Digit:
            lexer += 1
            -> Run
    return 0
EOF

# A multi-subscript target is still rooted in the driven value. Stage1 stores this as
# `Expr.IndexN`; stage0 represents the same source as an IndexExpr with Index2.
run_case "multi-index assignment target" stage1-legal <<'EOF'
def scan(table: mutable Table&) -> i64:
    machine over table[0, 0]:
        state Run
        start Run
        Run, _:
            table[0, 0] <- 1
            -> Run
    return 0
EOF

# A qualified value expression still contributes its base binding to the driven-resource
# set. `Scope` is a distinct AST node from `Field`; the root walker must recurse through it
# so mutating `resource` is not misclassified as foreign state.
run_case "qualified driven-resource root" stage1-legal <<'EOF'
def scan(resource: mutable Resource&) -> i64:
    machine over resource::current():
        state Run
        start Run
        Run, _:
            resource[0] <- 1
            -> Run
    return 0
EOF

echo "machine-over arm-law smoke OK: branch-local and shared transitions are path-checked; match/while/for/continue remain refused in BOTH compilers"
