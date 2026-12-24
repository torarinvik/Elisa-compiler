#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `-emit c-archive` leaves nothing in the folder for temporary files, whether it writes the
# archive or refuses the program.
#
# Usage: c_archive_scratch_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/c-archive-scratch.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "c archive scratch smoke FAIL: $*" >&2; exit 1; }
mkdir "$work/temporary"

leaves_nothing() {
    [[ -z "$(ls -A "$work/temporary")" ]] || fail "$1 leaves $(ls -A "$work/temporary")"
}

cat > "$work/unit.elisa" <<'PROGRAM'
def twice(value: i64) -> i64: value * 2
export fn scratch_twice(value: i64) -> i64 = twice
PROGRAM
TMPDIR="$work/temporary" "$ELISAC" -emit c-archive -o "$work/unit.a" "$work/unit.elisa" > "$work/out.txt" 2>&1 ||
    fail "no archive: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
ar t "$work/unit.a" | grep -qx 'elisacore_module.o' || fail "the archive has $(ar t "$work/unit.a" | tr '\n' ' ')"
leaves_nothing "an archive"

mkdir "$work/taken.a"
if TMPDIR="$work/temporary" "$ELISAC" -emit c-archive -o "$work/taken.a" "$work/unit.elisa" > "$work/out.txt" 2>&1; then
    fail "an archive in the place of a folder is reported as written"
fi
leaves_nothing "an archive that cannot be written"
echo "c archive scratch smoke OK: no file and no folder is left behind"
