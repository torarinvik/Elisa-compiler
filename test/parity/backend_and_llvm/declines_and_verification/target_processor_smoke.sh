#!/usr/bin/env bash
# The processor that a program is built for has one rule (Backend::chosen_target_processor), and
# everything that generates code follows it: the compiler itself, a project file that names the
# processor, and the linker of an LTO build.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-target-processor.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
unset ELISACORE_TARGET_CPU ELISA_STAGE1_TRIPLE
ELISA_CLANG_TOOL_FOR_TEST="${ELISA_CLANG:-$(command -v clang)}"
export ELISA_RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

fail() { echo "target processor smoke FAIL: $1" >&2; exit 1; }

case "$ELISA_HOST_ARCH" in
    x86_64) older=x86-64 newer=x86-64-v3 flag=-march= ;;
    *) older=generic newer=apple-m1 flag=-mcpu= ;;
esac

mkdir -p "$WORK/project/src" "$WORK/project/build"
cat >"$WORK/project/src/main.elisa" <<'ELISA'
def summed(values: view[f32], weights: view[f32]) -> f32:
    for value, weight in values.zip(weights) |total: f32 = 0.0| -> total:
        total <- total + value * weight

def main() -> i32:
    values: array[f32, 64] = [1.0 for _ in 0..<64]
    (summed(values[0:64], values[0:64]).i64() - 64).i32()
ELISA
write_project() { # PROCESSOR
    printf '{"targets": {"app": {"entry": "src/main.elisa", "emit": "obj", "opt": "O2", "output": "build/app.o", "target-cpu": "%s"}}}\n' "$1" >"$WORK/project/project.json"
}

# A project file means what the flag means.
for processor in "$older" "$newer"; do
    write_project "$processor"
    "$STAGE1" build --project "$WORK/project" >"$WORK/project.log" 2>&1 || { cat "$WORK/project.log" >&2; fail "the project for $processor does not build"; }
    mv "$WORK/project/build/app.o" "$WORK/$processor.project.o"
    "$STAGE1" -emit obj -O2 "-mcpu=$processor" -o "$WORK/project/build/app.o" "$WORK/project/src/main.elisa" >"$WORK/flag.log" 2>&1 || { cat "$WORK/flag.log" >&2; fail "-mcpu=$processor does not build"; }
    cmp "$WORK/$processor.project.o" "$WORK/project/build/app.o" || fail "a project file with $processor and -mcpu=$processor give different objects"
done
if cmp -s "$WORK/$older.project.o" "$WORK/$newer.project.o"; then fail "$older and $newer give the same object, so this shows nothing"; fi

# The linker of an LTO build gets the processor that the compiler chose.
cat >"$WORK/clang" <<SCRIPT
#!/usr/bin/env bash
printf '%s\n' "\$@" >>"$WORK/clang.arguments"
exec "$ELISA_CLANG_TOOL_FOR_TEST" "\$@"
SCRIPT
chmod +x "$WORK/clang"
linked_for() { # EXPECTED [FLAG...]
    local expected="$1"; shift
    : >"$WORK/clang.arguments"
    ELISA_CLANG="$WORK/clang" "$STAGE1" -emit exe -O2 -flto "$@" -o "$WORK/program" "$WORK/project/src/main.elisa" >"$WORK/link.log" 2>&1 || { cat "$WORK/link.log" >&2; fail "an LTO build with \"$*\" fails"; }
    "$WORK/program" || fail "the LTO program with \"$*\" fails"
    grep -Fxq -- "$flag$expected" "$WORK/clang.arguments" || fail "the linker with \"$*\" does not get $flag$expected"
}
linked_for native
linked_for native -mcpu=Host
linked_for "$older" "-mcpu=$older"
echo "target processor smoke OK"
