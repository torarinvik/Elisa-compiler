#!/usr/bin/env bash
# docs/125 §5 R1 (the machine arm law), stage1-OWNED (docs/125 step 13): a `machine from`
# arm body is STRAIGHT-LINE. Resolution is `next`/`done`, so hidden branching
# (`if`/`match`/`while`/`for`) and escapes (`return`/`break`/`continue`) in a body are
# refused BY STAGE1 ITSELF (P >= 1) rather than deferred to stage0. Mutation (the `<-`
# advance) and guarded terminators (`next X if C`) stay legal (P 0). Sibling of the
# machine-over arm law; mirrors stage0's parser/machine_from.go validateMachineFromArmStmt.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fail() { echo "machine-from arm-law smoke FAIL: $1" >&2; exit 1; }

# 1. LEGAL: a straight-line body (`n <- n - 1` mutation) + guarded/plain `next`/`done`
#    terminators parses clean.
out=$(printf 'const enum St of u8:\n    Step\n    Stop\ndef down(x: i64) -> i64:\n    n: mutable i64 = x\n    total: i64 = machine from St.Step decreases n:\n        St.Step:\n            n <- n - 1\n            next St.Stop if n <= 0\n            next St.Step\n        St.Stop:\n            done n\n    return total\n' | "$RPT")
grep -q "^P 0$" <<< "$out" || fail "legal straight-line body flagged: $out"

# 2. ILLEGAL: a hidden `if` in an arm body (should be a guarded `next`/`done` instead).
out=$(printf 'const enum St of u8:\n    Step\n    Stop\ndef down(x: i64) -> i64:\n    n: mutable i64 = x\n    total: i64 = machine from St.Step decreases n:\n        St.Step:\n            if n > 0:\n                n <- n - 1\n            next St.Stop if n <= 0\n            next St.Step\n        St.Stop:\n            done n\n    return total\n' | "$RPT")
grep -q "^P 0$" <<< "$out" && fail "hidden if in arm body NOT refused: $out"

# 3. ILLEGAL: a `return` escape (resolution is `done`, not a function return).
out=$(printf 'const enum St of u8:\n    Step\n    Stop\ndef down(x: i64) -> i64:\n    n: mutable i64 = x\n    total: i64 = machine from St.Step decreases n:\n        St.Step:\n            return 0\n        St.Stop:\n            done n\n    return total\n' | "$RPT")
grep -q "^P 0$" <<< "$out" && fail "return escape in arm body NOT refused: $out"

# 4. ILLEGAL: a `while` loop hidden in an arm body.
out=$(printf 'const enum St of u8:\n    Step\n    Stop\ndef down(x: i64) -> i64:\n    n: mutable i64 = x\n    total: i64 = machine from St.Step decreases n:\n        St.Step:\n            while n > 0:\n                n <- n - 1\n            next St.Stop\n        St.Stop:\n            done n\n    return total\n' | "$RPT")
grep -q "^P 0$" <<< "$out" && fail "hidden while in arm body NOT refused: $out"

# 5. LEGAL: an error union in an arm. `catch` is an EXPRESSION — stage0 reads a statement
# `catch` as an ExprStmt and accepts it here (verified: it emits an object). Stage1 models
# the same source as a `Stmt.Match` tagged `__catch_match`, so refusing every Match made
# stage1 OVER-strict and rejected a program stage0 compiles.
out=$(printf 'error LoadError:\n    Failed\n\ndef load(fail: bool) -> i64 error[LoadError]:\n    raise LoadError.Failed if fail\n    7\n\nconst enum St of u8:\n    Step\n    Stop\n\ndef down(x: i64) -> i64:\n    n: mutable i64 = x\n    total: i64 = machine from St.Step decreases n:\n        St.Step:\n            catch load(false):\n                loaded:\n                    n <- n - loaded\n                    true\n                error failure:\n                    n <- 0\n                    true\n            next St.Stop\n        St.Stop:\n            done n\n    return total\n' | "$RPT")
grep -q "^P 0$" <<< "$out" || fail "catch in arm body flagged: $out"

# 6. A prior catch with the same logical #line must not exempt this ordinary match.
# The catch token and match statement have distinct source offsets even though both are
# reported on line 101; the marker lookup must use both fields.
out=$(printf 'error LoadError:\n    Failed\n\ndef load() -> i64 error[LoadError]:\n    raise LoadError.Failed\n\n#line 100 catch-source.elisa\ndef unrelated() -> i64:\n    catch load():\n        value:\n            value\n        LoadError.Failed:\n            0\n\nconst enum St of u8:\n    Step\n    Stop\n\n#line 98 match-source.elisa\ndef invalid() -> i64:\n    total: i64 = machine from St.Step:\n        St.Step:\n            match true:\n                true:\n                    pass\n                false:\n                    pass\n            next St.Stop\n        St.Stop:\n            done 0\n    return total\n' | "$RPT")
grep -q "^P 0$" <<< "$out" && fail "same-line ordinary match was misclassified as catch: $out"
grep -q "machine arms cannot branch or loop" <<< "$out" || fail "same-line match did not trigger the machine arm law: $out"

echo "machine-from arm-law smoke OK: straight-line + catch legal; hidden if/match/while + return escape refused by stage1"
