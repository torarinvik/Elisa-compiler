#!/usr/bin/env bash
# An executable's `main` is called by the C runtime with the argument count and the
# argument strings. `-emit exe` accepts no parameters, the count, or the count and a
# pointer, and refuses any other parameter instead of building a program that reads the
# runtime's count or pointer as a value of another type.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"

bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
bash "$ROOT/scripts/build_runtime_object.sh" >/dev/null

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-entry-parameters.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

cat > "$WORK/count.elisa" <<'SRC'
def main(argc: i64, argv: mutable void&) -> i32:
    (argc + 10).i32()
SRC
"$STAGE1" -emit exe -o "$WORK/count" "$WORK/count.elisa"
set +e
"$WORK/count" first second
status=$?
set -e
if [[ "$status" != 13 ]]; then
    echo "FAIL: main(argc, argv) saw $((status - 10)) arguments, expected 3" >&2
    exit 1
fi

cat > "$WORK/strings.elisa" <<'SRC'
def main(arguments: darray[cstr]) -> i32:
    arguments.count.i32()
SRC
set +e
"$STAGE1" -emit exe -o "$WORK/strings" "$WORK/strings.elisa" 2> "$WORK/strings.err"
status=$?
set -e
if [[ "$status" == 0 ]]; then
    echo "FAIL: main(arguments: darray[cstr]) built an executable" >&2
    exit 1
fi
if ! grep -q "receives only the argument count and the argument strings" "$WORK/strings.err"; then
    echo "FAIL: expected the entry-parameter error, got:" >&2
    cat "$WORK/strings.err" >&2
    exit 1
fi
if [[ -e "$WORK/strings" ]]; then
    echo "FAIL: a refused executable was written" >&2
    exit 1
fi

echo "emit exe entry parameters: ok"
