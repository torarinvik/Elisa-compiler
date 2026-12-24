#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An impl may not ask more than its protocol (`requires`) nor promise less (`ensure`). Each impl is
# judged by its own conditions and by those of the protocol it names, also inside a module: several
# impls, and several protocols, have a method of the same name.
#
# Usage: test/parity/generics/impl_conditions_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/impl-conditions.XXXXXX")"
trap 'rm -rf "$work"' EXIT

cat > "$work/conditions.elisa" <<'EOF'
struct Quiet:
    value: i64
struct Renamed:
    value: i64
protocol Counted:
    def counted(self: Self, limit: i64) -> i64:
        requires limit > 0
        ensure result >= 0
impl Counted for Renamed:
    def counted(self: Renamed, bound: i64) -> i64:
        requires bound > 0
        ensure result >= 0
        0
module Inner:
    protocol Counted:
        def counted(self: Self, limit: i64) -> i64
    struct Loud:
        value: i64
    impl Counted for Quiet:
        def counted(self: Quiet, limit: i64) -> i64:
            2
    impl Counted for Loud:
        def counted(self: Loud, limit: i64) -> i64:
            requires limit > 5
            1
module Other:
    struct Silent:
        value: i64
    impl Counted for Silent:
        def counted(self: Silent, limit: i64) -> i64:
            requires limit > 0
            3
def main() -> i32:
    0
EOF
cat > "$work/expected" <<'EOF'
conditions.elisa:22: impl method "counted" for protocol "Counted" on Loud strengthens the precondition: the impl declares a `requires` the protocol method does not
conditions.elisa:29: impl method "counted" for protocol "Counted" on Silent weakens the postcondition: it does not guarantee an `ensure` the protocol method declares
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/conditions.elisa" 2>&1 | grep -v 'warning:' | sed "s|^[^:]*/||" > "$work/actual" || true
diff -u "$work/expected" "$work/actual" >&2 || { echo "impl conditions smoke FAIL: other impls blamed" >&2; exit 1; }
echo "impl conditions smoke OK"
