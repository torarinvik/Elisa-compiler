#!/usr/bin/env bash
# The DRIVER's own include expansion, exercised through the CLI with no wrapper in front.
#
# Nothing used to cover this. Every other gate reaches the driver through
# scripts/elisac_stage1.sh, which flattens `include` directives in bash/Python before the
# binary runs — so `expand_includes` in elisac.elisa, the driver's own copy of that logic,
# was only ever reached by a user typing `elisac-stage1 file.elisa` directly. It was broken
# in two ways that no gate could see:
#
#   * A line longer than ~519 bytes PANICKED in the arena. The per-line accumulator grew
#     while the output and seen-path buffers were already live below it, and the driver's
#     arena can only grow its TAIL allocation, so arena_realloc panicked with "cannot grow
#     in place: not the tail allocation". That is most of the compiler's own sources.
#   * Paths were recorded as given rather than absolutised, so the same file reached by two
#     different relative spellings did not dedup: the closure over src/driver/elisac.elisa
#     reported 575 files where stage0 reports 509.
#
# The checks below are the two failure modes plus byte-parity of the resulting closure.
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)/shared/run_timeout.sh"
RUN() { elisa_run_timeout 300 "$@"; }
set -u
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$BIN" || exit $?
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?

[ -x "$BIN" ] || { echo "cli_includes_smoke FAIL: no stage1 binary at $BIN" >&2; exit 1; }
[ -x "$ELISACORE_BIN" ] || { echo "cli_includes_smoke FAIL: no elisac at $ELISACORE_BIN" >&2; exit 1; }

# Use a physical path so diagnostic comparisons also work when TMPDIR contains
# a symlink, as it does under /var on macOS.
tmp_root="$(cd -P -- "${TMPDIR:-/tmp}" && pwd)" || exit $?
WORK="$(mktemp -d "$tmp_root/elisa-includes.XXXXXX")" || exit $?
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

pass=0; total=0
ok()   { pass=$((pass + 1)); }
fail() { echo "  FAIL $1"; }

# --- 1. Long lines ----------------------------------------------------------------------
# 519 bytes was the last width that worked and 522 the first that panicked, so the pair
# brackets the old boundary; the 8000-byte case is well past any plausible re-introduction.
for width in 400 522 8000; do
    total=$((total + 1))
    python3 - "$WORK/long_$width.elisa" "$width" <<'PY'
import sys
path, width = sys.argv[1], int(sys.argv[2])
pad = "x" * max(width - 30, 1)
open(path, "w").write("# %s\ndef main() -> i64:\n    return 0\n" % pad)
PY
    if RUN "$BIN" -emit deps -o "$WORK/long_$width.deps" "$WORK/long_$width.elisa" >/dev/null 2>&1; then
        ok
    else
        fail "long_line_$width: the CLI could not read a file with a ${width}-byte line (arena panic?)"
    fi
done

# --- 2. Dedup across differing relative spellings -----------------------------------------
# `sub/../shared.elisa` and `shared.elisa` are the same file. Recorded verbatim they are two
# entries; absolutised they are one. stage0 lists it once.
total=$((total + 1))
mkdir -p "$WORK/dedup/sub"
printf 'def shared() -> i64:\n    return 1\n' > "$WORK/dedup/shared.elisa"
printf 'include "../shared.elisa"\ndef mid() -> i64:\n    return shared()\n' > "$WORK/dedup/sub/mid.elisa"
printf 'include "./shared.elisa"\ninclude "./sub/mid.elisa"\ndef main() -> i64:\n    return mid()\n' > "$WORK/dedup/root.elisa"
"$ELISACORE_BIN" -emit deps -o "$WORK/dedup.s0" "$WORK/dedup/root.elisa" >/dev/null 2>&1
if RUN "$BIN" -emit deps -o "$WORK/dedup.s1" "$WORK/dedup/root.elisa" >/dev/null 2>&1 \
   && cmp -s "$WORK/dedup.s0" "$WORK/dedup.s1"; then
    ok
else
    echo "  FAIL dedup_relative_spellings: stage0 $(wc -l < "$WORK/dedup.s0" 2>/dev/null) entries, stage1 $(wc -l < "$WORK/dedup.s1" 2>/dev/null)"
fi

# --- 3. Byte-parity of the closure over the compiler's OWN sources -------------------------
# Real graphs, including the 509-file closure of the driver itself. A RELATIVE root path is
# used deliberately: absolutisation is the thing under test, and an absolute argument would
# pass even with it removed.
for root in src/lexer/lexer.elisa src/parser/parser.elisa src/backend/codegen.elisa \
            src/semantic/semantic.elisa src/driver/elisac.elisa; do
    for mode in deps deps-json; do
        total=$((total + 1))
        name="$(basename "$root" .elisa)_$mode"
        ( cd "$ROOT" && "$ELISACORE_BIN" -emit "$mode" -o "$WORK/$name.s0" "$root" >/dev/null 2>&1 )
        if ( cd "$ROOT" && RUN "$BIN" -emit "$mode" -o "$WORK/$name.s1" "$root" >/dev/null 2>&1 ) \
           && cmp -s "$WORK/$name.s0" "$WORK/$name.s1"; then
            ok
        else
            fail "$name: closure differs from stage0 ($(wc -l < "$WORK/$name.s0" 2>/dev/null) vs $(wc -l < "$WORK/$name.s1" 2>/dev/null) entries)"
        fi
    done
done

# --- 4. The CLI compiles the compiler ------------------------------------------------------
# The end the other three serve: `elisac-stage1 src/driver/elisac.elisa` with no wrapper and
# no pre-flattening. Asserts a non-trivial object rather than just rc=0, because an empty
# object would also exit 0.
total=$((total + 1))
if ( cd "$ROOT" && bash "$ROOT/test/parity/shared/compiler_rebuild_timeout.sh" --stage1-cold "$BIN" -o "$WORK/self.o" src/driver/elisac.elisa >"$WORK/self.log" 2>&1 ) \
   && [ -s "$WORK/self.o" ] \
   && [ "$(wc -c < "$WORK/self.o")" -gt 1000000 ]; then
    ok
else
    fail "self_compile: the CLI could not compile src/driver/elisac.elisa unaided"
    cat "$WORK/self.log" >&2
    rm -f "$WORK/self.o"
fi

# --- 5. The driver's flattening and the wrapper's agree, BYTE FOR BYTE ---------------------
# Both routes compile the same sources; the only difference is who expanded the includes. The
# objects must therefore be identical. They were not: the driver's expansion emitted one extra
# blank line per included file, which shifted every subsequent line and so renamed the
# internal loop-lambda symbols that carry a line number (3 of 22548 differed over the
# compiler's own sources). This is the check that has to hold before the wrapper's flattening
# can be deleted, so it is asserted rather than left as a footnote.
total=$((total + 1))
if [ ! -s "$WORK/self.o" ]; then
    fail "flattening_agrees: direct CLI compile did not produce an object to compare"
elif ! ( cd "$ROOT" && bash "$ROOT/test/parity/shared/compiler_rebuild_timeout.sh" --stage1-cold bash scripts/elisac_stage1.sh -o "$WORK/flat_wrap.o" src/driver/elisac.elisa >"$WORK/flat_wrap.log" 2>&1 ); then
    fail "flattening_agrees: wrapper compile failed"
    cat "$WORK/flat_wrap.log" >&2
elif cmp -s "$WORK/self.o" "$WORK/flat_wrap.o"; then
    ok
else
    echo "  FAIL flattening_agrees: driver-flattened and wrapper-flattened objects differ"
    echo "    $(wc -c < "$WORK/self.o") vs $(wc -c < "$WORK/flat_wrap.o" 2>/dev/null) bytes; differing symbols: $(diff <(nm "$WORK/flat_wrap.o" 2>/dev/null | awk '{print $2,$3}' | sort) <(nm "$WORK/self.o" 2>/dev/null | awk '{print $2,$3}' | sort) | grep -c '^[<>]')"
fi

# --- 6. Diagnostics name the ORIGINAL file and line ----------------------------------------
# stage1 used to report the line in the FLATTENED unit against the ROOT path, so in any
# program with includes the location named a line the reader could not find, and a fault
# inside an included file was attributed to the root file entirely.
#
# Compared against stage0 with the COLUMN SPAN stripped: stage1 has no columns yet (the AST
# carries only a line), which is tracked separately. Everything left — the path and the line
# — must match exactly.
mkdir -p "$WORK/loc"
printf 'def b1() -> i64:\n    return 1\n' > "$WORK/loc/b.elisa"
printf 'def c1() -> i64:\n    return 2\n\ndef c2() -> i64:\n    return oops_in_c\n' > "$WORK/loc/c.elisa"
printf 'include "./b.elisa"\ninclude "./c.elisa"\ndef main() -> i64:\n    return oops_in_root\n' > "$WORK/loc/a.elisa"

# strip_cols: PATH:LINE:COLS: msg -> PATH:LINE: msg   (stage0 only; stage1 emits no columns)
loc_of() { sed -E 's/^([^:]*):([0-9]+):[0-9]+(-[0-9]+)?: /\1:\2: /' | head -1; }

total=$((total + 1))
want="$("$ELISACORE_BIN" -emit semantic "$WORK/loc/a.elisa" 2>&1 >/dev/null | grep oops_in_c | loc_of)"
got="$(RUN "$BIN" -o "$WORK/loc/a.o" "$WORK/loc/a.elisa" 2>&1 | grep oops_in_c | loc_of)"
if [ -n "$want" ] && [ "$want" = "$got" ]; then
    ok
else
    echo "  FAIL location_in_included_file:"; echo "    stage0: $want"; echo "    stage1: $got"
fi

# The same run must also place the ROOT file's own fault correctly — the root RESUMES after
# each include, so its later lines are the case a start-of-file-only map gets wrong.
total=$((total + 1))
want="$("$ELISACORE_BIN" -emit semantic "$WORK/loc/a.elisa" 2>&1 >/dev/null | grep oops_in_root | loc_of)"
got="$(RUN "$BIN" -o "$WORK/loc/a.o" "$WORK/loc/a.elisa" 2>&1 | grep oops_in_root | loc_of)"
if [ -n "$want" ] && [ "$want" = "$got" ]; then
    ok
else
    echo "  FAIL location_in_root_after_includes:"; echo "    stage0: $want"; echo "    stage1: $got"
fi

# A deduplicated include (the same file reached twice, here directly and through c.elisa)
# contributes nothing to the buffer but still costs it stage0's newline-guard byte: an empty
# buffer line the line map must count, or every line after it is mislocated by one line per
# deduplicated include.
mkdir -p "$WORK/dedup_loc"
printf 'def b1() -> i64:\n    return 1\n' > "$WORK/dedup_loc/b.elisa"
printf 'include "./b.elisa"\ndef c1() -> i64:\n    return oops_in_c\n' > "$WORK/dedup_loc/c.elisa"
printf 'include "./b.elisa"\ninclude "./c.elisa"\ninclude "./b.elisa"\ndef main() -> i64:\n    return oops_in_root\n' > "$WORK/dedup_loc/a.elisa"
for needle in oops_in_c oops_in_root; do
    total=$((total + 1))
    want="$("$ELISACORE_BIN" -emit semantic "$WORK/dedup_loc/a.elisa" 2>&1 >/dev/null | grep "$needle" | loc_of)"
    got="$(RUN "$BIN" -o "$WORK/dedup_loc/a.o" "$WORK/dedup_loc/a.elisa" 2>&1 | grep "$needle" | loc_of)"
    if [ -n "$want" ] && [ "$want" = "$got" ]; then
        ok
    else
        echo "  FAIL location_after_deduplicated_include ($needle):"; echo "    stage0: $want"; echo "    stage1: $got"
    fi
done

# The paths collected from source are byte buffers, but path normalization and POSIX open
# consume C strings. An embedded NUL must be rejected before either boundary can truncate it
# and accidentally import a different, valid file.
mkdir -p "$WORK/nul"
printf 'def nul_import_identity(x: i64) -> i64:\n    ensure result == x\n    return x\n' > "$WORK/nul/included.elisa"
python3 - "$WORK/nul/entry.elisa" <<'PY'
from pathlib import Path
import sys

Path(sys.argv[1]).write_bytes(
    b'include "./included.elisa\x00ignored.elisa"\n'
    b'def use_nul_import(x: i64) -> i64:\n'
    b'    ensure result == x\n'
    b'    return nul_import_identity(x)\n'
)
PY
total=$((total + 1))
if RUN "$BIN" -o "$WORK/nul/entry.o" "$WORK/nul/entry.elisa" >"$WORK/nul/stderr" 2>&1; then
    fail "include_path_nul: the compiler truncated an invalid path and accepted the source"
elif grep -q 'could not read source or included file' "$WORK/nul/stderr" \
     && [ ! -e "$WORK/nul/entry.o" ]; then
    ok
else
    fail "include_path_nul: the compiler did not reject the path cleanly or wrote an object"
fi

# stage0's include preprocessor also takes the BRACE form (parseIncludeDirective):
# `{$I 'p'}`, `{$I "p"}`, `{$I p}` and the `{$include ...}` long form, keyword case
# insensitive. The driver took only `include "p"` / `#include "p"`, so
# elisa-proof/examples/include_macro.elisa -- which stage0 compiles with no diagnostics --
# came out as four `unexpected token { at top level` per directive. A bare argument holding
# whitespace is NOT a path, which is stage0's rule and the last case below.
mkdir -p "$WORK/brace"
printf 'def brace_identity(x: i64) -> i64:\n    ensure result == x\n    return x\n' > "$WORK/brace/included.elisa"
brace_case() {
    directive="$1"
    label="$2"
    mkdir -p "$WORK/brace/$label"
    cp "$WORK/brace/included.elisa" "$WORK/brace/$label/included.elisa"
    {
        printf '%s\n' "$directive"
        printf 'def use_brace_import(x: i64) -> i64:\n    ensure result == x\n    return brace_identity(x)\n'
    } > "$WORK/brace/$label/entry.elisa"
    total=$((total + 1))
    if RUN "$BIN" -o "$WORK/brace/$label/entry.o" "$WORK/brace/$label/entry.elisa" >"$WORK/brace/$label/stderr" 2>&1 \
       && [ -s "$WORK/brace/$label/entry.o" ]; then
        ok
    else
        fail "include_brace_$label: the driver did not expand $directive"
    fi
}
brace_case "{\$I './included.elisa'}" single_quoted
brace_case "{\$I \"./included.elisa\"}" double_quoted
brace_case "{\$I ./included.elisa}" bare
brace_case "{\$include \"./included.elisa\"}" long_keyword
brace_case "{\$INCLUDE \"./included.elisa\"}" upper_keyword

# A bare argument with whitespace is refused rather than guessed at, so the directive stays
# an ordinary line and the source fails to parse.
mkdir -p "$WORK/brace/spaced"
printf 'def brace_identity(x: i64) -> i64:\n    ensure result == x\n    return x\n' > "$WORK/brace/spaced/included.elisa"
{
    printf '{$I ./included.elisa extra}\n'
    printf 'def use_brace_import(x: i64) -> i64:\n    ensure result == x\n    return brace_identity(x)\n'
} > "$WORK/brace/spaced/entry.elisa"
total=$((total + 1))
if RUN "$BIN" -o "$WORK/brace/spaced/entry.o" "$WORK/brace/spaced/entry.elisa" >"$WORK/brace/spaced/stderr" 2>&1; then
    fail "include_brace_spaced: a bare argument with whitespace was treated as a path"
else
    ok
fi

# `-I DIR` (repeatable): a relative include missing beside its including file is looked for in
# each directory in turn, the first readable one winning, as stage0's project system does with
# its include directories. The file beside the includer still wins over every directory.
mkdir -p "$WORK/search/root" "$WORK/search/first/library" "$WORK/search/second/library"
printf 'def searched() -> i64:\n    return 1\n' > "$WORK/search/first/library/searched.elisa"
printf 'def searched() -> i64:\n    return 2\n' > "$WORK/search/second/library/searched.elisa"
printf 'def only_second() -> i64:\n    return 3\n' > "$WORK/search/second/library/only_second.elisa"
printf 'include "library/searched.elisa"\ninclude "library/only_second.elisa"\ndef main() -> i64:\n    return searched() + only_second()\n' > "$WORK/search/root/entry.elisa"
search_deps() { RUN "$BIN" -emit deps -o "$WORK/search/$1.deps" "${@:2}" "$WORK/search/root/entry.elisa" >"$WORK/search/$1.stderr" 2>&1; }

total=$((total + 1))
if search_deps ordered -I "$WORK/search/first" -I "$WORK/search/second" \
   && grep -q "first/library/searched.elisa" "$WORK/search/ordered.deps" \
   && ! grep -q "second/library/searched.elisa" "$WORK/search/ordered.deps" \
   && grep -q "second/library/only_second.elisa" "$WORK/search/ordered.deps"; then
    ok
else
    fail "include_directories_in_order: the first -I directory holding a file did not win"
fi

total=$((total + 1))
if ( cd "$WORK/search" && RUN "$BIN" -emit deps -o "$WORK/search/relative.deps" -I second "$WORK/search/root/entry.elisa" >/dev/null 2>&1 ) \
   && grep -q "second/library/searched.elisa" "$WORK/search/relative.deps"; then
    ok
else
    fail "include_directory_relative: a relative -I directory did not resolve from the working directory"
fi

mkdir -p "$WORK/search/root/library"
printf 'def searched() -> i64:\n    return 4\n' > "$WORK/search/root/library/searched.elisa"
total=$((total + 1))
if search_deps beside -I "$WORK/search/first" -I "$WORK/search/second" \
   && grep -q "root/library/searched.elisa" "$WORK/search/beside.deps" \
   && ! grep -q "first/library/searched.elisa" "$WORK/search/beside.deps"; then
    ok
else
    fail "include_beside_wins: an -I directory shadowed the file beside its includer"
fi

total=$((total + 1))
if search_deps unsearched -I "$WORK/search/first"; then
    fail "include_directory_missing_file: a file in no directory was accepted"
elif grep -q 'could not read source or included file' "$WORK/search/unsearched.stderr"; then
    ok
else
    fail "include_directory_missing_file: the unreadable include was not reported"
fi

total=$((total + 1))
if RUN "$BIN" -emit deps -o "$WORK/search/novalue.deps" "$WORK/search/root/entry.elisa" -I >"$WORK/search/novalue.stderr" 2>&1; then
    fail "include_directory_without_value: a trailing -I was accepted"
elif grep -q 'missing value after -I' "$WORK/search/novalue.stderr"; then
    ok
else
    fail "include_directory_without_value: the missing value was not reported"
fi

# --- 9. An empty included file --------------------------------------------------------------
# It adds nothing. Counted as a failed expansion, it made the driver compile the top source
# without any of its includes, and declarations went missing with no word about why.
total=$((total + 1))
mkdir -p "$WORK/empty"
: > "$WORK/empty/empty.elisa"
printf 'def before() -> i64:\n    1\ninclude "./empty.elisa"\ndef after() -> i64:\n    2\n' > "$WORK/empty/middle.elisa"
printf 'include "./middle.elisa"\ndef main() -> i64:\n    before() + after()\n' > "$WORK/empty/main.elisa"
RUN "$BIN" -emit ast -o "$WORK/empty.ast" "$WORK/empty/main.elisa" >"$WORK/empty.stderr" 2>&1
if [ "$(grep -cE '^def (before|after|main)\(' "$WORK/empty.ast")" -eq 3 ]; then
    ok
else
    fail "empty_include: declarations beside an empty include are missing: $(head -c 300 "$WORK/empty.ast" "$WORK/empty.stderr")"
fi

if [ "$pass" -ne "$total" ]; then
    echo "cli_includes_smoke FAILED: passed=$pass total=$total"
    exit 1
fi
echo "cli_includes_smoke OK: $pass/$total (driver-side include expansion, no wrapper)"
