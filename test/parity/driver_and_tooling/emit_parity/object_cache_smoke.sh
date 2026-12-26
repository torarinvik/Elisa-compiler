#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The cache of whole objects (ELISA_STAGE1_OBJECT_CACHE_DIR, src/driver/host/object_cache.elisa).
# What a compilation takes from it must be byte for byte what it would have made, it must take
# nothing where anything that decides the object differs, and the program is checked in any case.
#
# Usage: test/parity/driver_and_tooling/emit_parity/object_cache_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/object-cache.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
fail() { echo "object cache smoke FAIL: $*" >&2; exit 1; }
cache="$work/cache"

# write_program FACTOR: a program that calls a function of another file.
write_program() {
    cat > "$work/part.elisa" <<EOF
module Scale:
    public:
        def scaled(number: i32) -> i32:
            number * $1
EOF
    cat > "$work/program.elisa" <<EOF
include "part.elisa"
def main() -> i32:
    total: i32 = Scale::scaled(3) + Scale::scaled(4)
    total
EOF
}

# compiled WANTED ARGUMENTS...: compiles to $work/output, which must be what a compilation
# without the cache makes, and must have been a `hit` or a `miss`.
compiled() {
    local wanted="$1"
    shift
    "$ELISAC" "$@" -o "$work/output" "$work/program.elisa" > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "$* without the cache"; }
    cp "$work/output" "$work/expected"
    echo "what was there" > "$work/output"
    ELISA_STAGE1_OBJECT_CACHE_DIR="$cache" ELISA_STAGE1_TIMINGS=1 \
        "$ELISAC" "$@" -o "$work/output" "$work/program.elisa" > "$work/log" 2>&1 || { cat "$work/log" >&2; fail "$* with the cache"; }
    grep -qx "stage1-object-cache: $wanted" "$work/log" || { grep stage1-object-cache "$work/log" >&2 || true; fail "$*: wanted a $wanted"; }
    cmp -s "$work/output" "$work/expected" || fail "$*: another output than without the cache"
}

write_program 2
compiled miss -O2 -emit obj
compiled hit -O2 -emit obj
# An edit in another file than the one compiled, and its taking back.
write_program 5
compiled miss -O2 -emit obj
compiled hit -O2 -emit obj
write_program 2
compiled hit -O2 -emit obj
# A comment at the end changes nothing that is compiled.
echo "# The end." >> "$work/program.elisa"
compiled hit -O2 -emit obj

# Another level, another setting, another option of LLVM and another processor.
compiled miss -O1 -emit obj
compiled miss -O2 -fstrict-fp -emit obj
ELISA_STAGE1_PIC=1 compiled miss -O2 -emit obj
ELISA_LLVM_OPTIONS=-opt-bisect-limit=0 compiled miss -O2 -emit obj
compiled miss -O2 -mcpu=generic -emit obj
# So does the compiler itself.
cp "$ELISAC" "$work/another-compiler"
another="$work/another-compiler"
(ELISAC="$another"; [[ "$(head -c 2 "$another")" == "#!" ]] || compiled miss -O2 -emit obj)

# A program takes its object from there and is linked. An unoptimised one has no use for it.
compiled miss -O2 -emit exe
compiled hit -O2 -emit exe
status=0; "$work/output" || status=$?
[[ $status -eq 14 ]] || fail "the program from the cache gave $status"
ELISA_STAGE1_OBJECT_CACHE_DIR="$cache" ELISA_STAGE1_TIMINGS=1 "$ELISAC" -O0 -emit obj -o "$work/output" "$work/program.elisa" 2>&1 | grep -q stage1-object-cache && fail "an unoptimised object used the cache"

# The program is checked in any case, in one process or in two. The function made private leaves the
# module as it is, so the object is there, and the refused program leaves the output that was there.
write_program 2
compiled hit -O2 -emit obj
sed -i.before 's/public:/private:/' "$work/part.elisa"
for beside in 0 1; do
    echo "what was there" > "$work/output"
    status=0
    ELISA_STAGE1_OBJECT_CACHE_DIR="$cache" ELISA_STAGE1_CHECK_BESIDE_GENERATION=$beside \
        "$ELISAC" -O2 -emit obj -o "$work/output" "$work/program.elisa" > "$work/log" 2>&1 || status=$?
    [[ $status -ne 0 ]] || fail "a refused program was compiled"
    grep -q "private" "$work/log" || { cat "$work/log" >&2; fail "refused for another reason"; }
    [[ "$(cat "$work/output")" == "what was there" ]] || fail "a refused program changed the output"
done
write_program 2

# An edit of what this program does not call leaves its module as it was. That holds for a program
# whose helpers are copied for a handler too: a copy's name does not tell where in the whole program
# the helper stands. Two helpers of one name on the same line of their files stay apart.
write_helper() {
    printf 'module %s:\n    public:\n        def counted() -> i32 can[Count]:\n            Count.next() + %s\n' "$1" "$2" > "$work/$1.elisa"
}
write_helper Near 10
write_helper Far 20
printf 'effect Count:\n    def next() -> i32\n' > "$work/count.elisa"
cat > "$work/program.elisa" <<'EOF'
include "part.elisa"
include "count.elisa"
include "Near.elisa"
include "Far.elisa"
handler static Ones() for Count:
    def next() -> i32:
        return 1
def main() -> i32:
    can Count with Ones:
        return Near::counted() * Far::counted() - 200
EOF
echo "# Nothing here." > "$work/part.elisa"
compiled miss -O2 -emit exe
status=0; "$work/output" || status=$?
[[ $status -eq 31 ]] || fail "the helpers of one name gave $status"
printf 'def never_called(number: i32) -> i32:\n    number * 3\n' > "$work/part.elisa"
compiled hit -O2 -emit exe
write_program 2
compiled hit -O2 -emit obj

# A damaged entry is no entry: cut short, and with one byte changed.
damaged() {
    python3 - "$cache" "$1" <<'EOF'
import pathlib, sys
for entry in pathlib.Path(sys.argv[1]).iterdir():
    contents = bytearray(entry.read_bytes())
    if sys.argv[2] == "short":
        del contents[len(contents) // 2:]
    elif sys.argv[2] == "changed":
        contents[-1] ^= 1
    else:
        # Another object, whole in itself.
        contents[80] ^= 1
        total = 14695981039346656037
        for byte in contents[80:]:
            total = ((total ^ byte) * 1099511628211) % 2**64
        contents[64:80] = f"{total:016x}".encode()
    entry.write_bytes(contents)
EOF
}
for how in short changed; do
    damaged "$how"
    compiled miss -O2 -emit obj
    compiled hit -O2 -emit obj
done

# The comparison makes the object in any case. It accepts what is right and refuses what is not.
checked() {
    ELISA_STAGE1_OBJECT_CACHE_CHECK=1 ELISA_STAGE1_OBJECT_CACHE_DIR="$cache" \
        "$ELISAC" -O2 -emit obj -o "$work/output" "$work/program.elisa" > "$work/log" 2>&1
}
checked || { cat "$work/log" >&2; fail "the comparison refused the right object"; }
damaged replaced
if checked; then fail "the comparison accepted another object"; fi
grep -q "the object cache has another object than" "$work/log" || { cat "$work/log" >&2; fail "the comparison did not say why"; }

# The C code between Python and a module is compiled once, and again when the module offers something
# else. What is kept is what clang makes: the comparison would refuse another object.
module_built() {
    ELISA_STAGE1_OBJECT_CACHE_DIR="$cache" ELISA_CLANG="$work/clang" "$ELISAC" -O2 -emit pymodule-so -o "$work/kept.so" "$work/kept.elisa" > "$work/log" 2>&1
}
write_module() {
    printf 'def %s(number: i64) -> i64:\n    number * %s\nexport pymodule kept:\n    fn %s\n' "$1" "$2" "$1" > "$work/kept.elisa"
}
if command -v python3 > /dev/null && real_clang="$(command -v "${ELISA_CLANG:-clang}")"; then
    printf '#!/bin/sh\ncase " $* " in *" -c "*module.c*) echo compiled >> "%s/compiled";; esac\nexec "%s" "$@"\n' "$work" "$real_clang" > "$work/clang"
    chmod +x "$work/clang"
    rm -rf "$cache" && : > "$work/compiled"
    for step in "scaled 2 6 1" "scaled 5 15 1" "enlarged 5 15 2" "scaled 2 6 2"; do
        read -r name factor result times <<< "$step"
        write_module "$name" "$factor"
        module_built || { cat "$work/log" >&2; fail "the module with $name was not built"; }
        [[ "$(cd "$work" && python3 -c "import kept; print(kept.$name(3))")" == "$result" ]] || fail "$name of the module gave another result"
        [[ "$(wc -l < "$work/compiled" | tr -d ' ')" == "$times" ]] || fail "$step: the C code was compiled $(wc -l < "$work/compiled") times"
    done
    ELISA_STAGE1_OBJECT_CACHE_CHECK=1 module_built || { cat "$work/log" >&2; fail "the comparison refused the right C object"; }
fi

# Of one source and target the last four objects stay, and nothing else is left behind.
rm -rf "$cache"
for factor in 2 3 4 5 6 7; do
    write_program "$factor"
    compiled miss -O2 -emit obj
done
[[ "$(ls "$cache" | wc -l | tr -d ' ')" == 4 ]] || { ls "$cache" >&2; fail "not four objects"; }
write_program 4
compiled hit -O2 -emit obj
write_program 2
compiled miss -O2 -emit obj
# A folder that cannot be made only means misses.
echo "a file" > "$work/file"
cache="$work/file/cache" compiled miss -O2 -emit obj
echo "object cache smoke: OK"
