#!/usr/bin/env bash
# gate-product: none
# Name-resolution smoke for the stage1 resolver.
#
# Builds lex -> parse -> resolve end-to-end and asserts that a fixture with exactly
# one undefined value-position identifier reports exactly one unresolved reference
# (all params/locals/globals resolve). Exercises the typed expr/stmt stores via the
# expression-tree walk and confirms the resolver result survives the region-poly return.
# The same object carries the symbol-collection probe (symbol_collection_probe.elisa):
# symbol and duplicate counts, declaration IDs and shadowed binding IDs; and the type-table
# probe (type_table_probe.elisa): the interned tuple, container, optional and reference rows;
# and the captured-loop view and index controls (../semantic_pass_units/{loop_view,index}_probe.elisa).
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"

source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"

command -v clang >/dev/null 2>&1 || { echo "error: missing clang" >&2; exit 2; }

FIX="$REPO_ROOT/test/parity/semantic_analysis/name_resolution_and_scopes/resolve_smoke.elisa"
[[ -f "$FIX" ]] || { echo "error: missing resolve smoke fixture: $FIX" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

cat > "$WORK/driver.c" <<'EOF'
#include "resolve_smoke.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint8_t *slurp(const char *path, size_t *out_len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *b = (uint8_t *)malloc((size_t)n + 1);
    if (!b) { fclose(f); return NULL; }
    if (fread(b, 1, (size_t)n, f) != (size_t)n) { fclose(f); free(b); return NULL; }
    fclose(f); b[n] = 0; *out_len = (size_t)n; return b;
}

int main(int argc, char **argv) {
    /* With file args: resolve each file and print "<total_unresolved> <file_count>"
       (per-file counts to stderr) — the self-resolve diagnostic. */
    if (argc >= 2) {
        /* Whole-program resolution: concatenate all files into one buffer so a single
           combined symbol table sees every module + cross-file declaration, then
           resolve once. This is the cross-file self-resolve measurement. */
        size_t cap = 1 << 20, len = 0; int files = 0;
        uint8_t *buf = (uint8_t *)malloc(cap);
        for (int i = 1; i < argc; i++) {
            size_t n = 0; uint8_t *s = slurp(argv[i], &n);
            if (!s) { fprintf(stderr, "read failed: %s\n", argv[i]); return 3; }
            while (len + n + 1 > cap) { cap <<= 1; buf = (uint8_t *)realloc(buf, cap); }
            for (size_t j = 0; j < n; j++) buf[len++] = s[j];
            buf[len++] = '\n';
            files++;
            free(s);
        }
        uint64_t total = 0;
        resolve_smoke_export(buf, len, &total);
        free(buf);
        printf("%llu %d\n", (unsigned long long)total, files);
        return 0;
    }
    /* helper (global), a (param), y (local) all resolve; undefined_thing does not.
       classify() exercises match-arm PATTERN bindings: `val` (a Variant field
       subpattern) and `other` (a bare binding) are used in their arm bodies, so they
       must resolve. Before the resolver gathered pattern bindings these counted as
       two spurious unresolved refs — keeping the total at 3 proves the fix.
       nested_mod exercises Decl.Module recursion: inside() calls the file-global
       helper (must resolve across the module boundary) and references
       undefined_in_module (must be caught — if resolve_decls treated Decl.Module as
       a no-op, this reference would never be walked at all, silently DECREASING the
       total instead of correctly adding to it).
       pairs_use() exercises a destructuring `for k, v in ...` loop: both loop
       variables are used in the body, so both must resolve (before all loop vars
       were recorded, `v` was a spurious unresolved ref).
       refine() exercises `is` refinement bindings (bare `m`, variant `Stmt.Return(rv,
       ln)`) and an `as` cast: the bound names are used in the bodies and must resolve,
       and the `is`/`as` right operands (a binding target and a type) must NOT be
       counted as value references.
       has_match() exercises a quantifier `any x in items where x == needle`: the
       bound `x` is used in the `where` clause and must resolve (before quantifiers
       were modeled, `any` parsed as a bare ident and `x` was unresolved).
       recover() exercises prefix-clause bindings: a `catch` success arm `slot:`
       binds the result and `error e:` binds the error; both are used in their arm
       bodies and must resolve (before, the prefix was skipped and the binding lost). */
    const char *src =
        "def helper(x: int) -> int:\n"
        "    return x\n"
        "\n"
        "def classify(node: int) -> int:\n"
        "    match node:\n"
        "        Stmt.VarDecl(name, ty, val, ln):\n"
        "            return helper(val)\n"
        "        other:\n"
        "            return helper(other)\n"
        "\n"
        "def pairs_use(pairs: int) -> int:\n"
        "    total: int = 0\n"
        "    for k, v in pairs:\n"
        "        total <- total + helper(k) + helper(v)\n"
        "    return total\n"
        "\n"
        "def has_match(items: int, needle: int) -> bool:\n"
        "    return any x in items where x == needle\n"
        "\n"
        "def recover(arg: int) -> int:\n"
        "    catch helper(arg):\n"
        "        slot:\n"
        "            return helper(slot)\n"
        "        error e:\n"
        "            return helper(e)\n"
        "    return arg\n"
        "\n"
        "def refine(node: int) -> int:\n"
        "    if helper(node) is m:\n"
        "        return helper(m)\n"
        "    if node is Stmt.Return(rv, ln):\n"
        "        return helper(rv)\n"
        "    return helper(node.int())\n"
        "\n"
        /* Pattern forms the frontend doesn't use itself (so unexercised by self-parse) —
           covered here by crafted arms. Each binds names that are USED in the arm body, so
           if the pattern fell back to `Other` (no bindings gathered) the uses would become
           unresolved and the total would exceed 1. Keeping the total at 1 proves the
           struct/tuple/or/type-binder patterns are structurally decomposed.
           struct_pat: `Foo{a, b: c}` binds `a` (shorthand) and `c` (labeled subpattern).
           tuple_pat: `x, y` binds both tuple elements.
           binder_pat: `Statement s` (category arm) binds `s`.
           or_pat: `A(p) | B(p)` binds `p` in each alternative; used in the body. */
        "def struct_pat(node: int) -> int:\n"
        "    match node:\n"
        "        Shape{a, b: c}:\n"
        "            return helper(a) + helper(c)\n"
        "        _:\n"
        "            return 0\n"
        "\n"
        "def tuple_pat(node: int) -> int:\n"
        "    match node:\n"
        "        x, y:\n"
        "            return helper(x) + helper(y)\n"
        "\n"
        "def binder_pat(node: int) -> int:\n"
        "    match node:\n"
        "        Statement s:\n"
        "            return helper(s)\n"
        "        _:\n"
        "            return 0\n"
        "\n"
        "def or_pat(node: int) -> int:\n"
        "    match node:\n"
        "        Stmt.A(p) | Stmt.B(p):\n"
        "            return helper(p)\n"
        "        _:\n"
        "            return 0\n"
        "\n"
        /* extern declarations register the external name as a symbol. `ext_fn` is called
           below; if the extern decl were dropped (the old placeholder behavior) the call
           would be unresolved and the total would exceed 1. */
        "extern ext_fn(x: int) -> int\n"
        "\n"
        "def use_extern(a: int) -> int:\n"
        "    return ext_fn(a)\n"
        "\n"
        /* Generic declaration names are function-scoped semantic bindings. Both
           the explicit specialization and size_of type operand must resolve T;
           dropping the generic header would add two spurious unresolved refs. */
        "def generic_id[T](value: T) -> usize:\n"
        "    return size_of(T) + size_of(SetBucket[T]) + helper[T](0) + helper[cstr[key_shape]](0) + ctx_hash_value(0)\n"
        "\n"
        /* nested_mod exercises Decl.Module recursion in resolve_decls: a function body
           INSIDE a module must still be walked. `helper` is a file-global, so calling
           it here proves cross-module resolution works; `undefined_in_module` is
           deliberately undefined and must be caught ONLY if the module's body is
           actually recursed into (if Decl.Module were a no-op, this reference would
           never be walked and would silently vanish from the count instead of adding
           1 to it). */
        "module nested_mod:\n"
        "    def inside(a: int) -> int:\n"
        "        return helper(a) + undefined_in_module\n"
        "\n"
        /* build_pt exercises walk_expr's Construct case: the struct-literal field
           VALUES are references that must be walked, but the field LABELS (x/y) and
           the constructor type (Point, a declared struct) are not. `a` resolves
           (param); `undefined_field` is deliberately undefined and must be caught
           (if Construct skipped field values it would silently vanish). Point is
           declared so its resolution is separate from the field-value walk. */
        "struct Point:\n"
        "    x: int\n"
        "    y: int\n"
        "\n"
        "def build_pt(a: int) -> int:\n"
        "    return Point{x: a, y: undefined_field}\n"
        "\n"
        "def main(a: int) -> int:\n"
        "    y: int = helper(a)\n"
        "    return y + undefined_thing\n";
    size_t n = 0; while (src[n]) n++;
    uint64_t unresolved = 0;
    resolve_smoke_export((uint8_t *)src, n, &unresolved);
    /* Diagnostics-layer position check: the checker must report the UndefinedName
       diagnostic at the right source line. `missing` is undefined on line 2. */
    const char *dsrc = "def f(a: int) -> int:\n    return missing\n";
    size_t dn = 0; while (dsrc[dn]) dn++;
    uint64_t dcount = 0; uint32_t dline = 0;
    diag_probe_export((uint8_t *)dsrc, dn, &dcount, &dline);
    if (dcount != 1 || dline != 2) {
        fprintf(stderr, "diag probe FAILED: count=%llu line=%u (want count=1 line=2)\n",
                (unsigned long long)dcount, dline);
        return 4;
    }

    /* Capture-mutability check: capturing an immutable outer binding in a value block
       must report CaptureImmutable at the block line. `total` is immutable here. */
    const char *csrc =
        "def f(xs: darray[i64]) -> i64:\n"
        "    total: i64 = 0\n"
        "    r: i64 =\n"
        "        for x in xs |acc = 0, total| -> acc:\n"
        "            acc <- acc + 1\n"
        "    return r\n";
    size_t cn = 0; while (csrc[cn]) cn++;
    uint64_t ccount = 0; uint32_t cline = 0;
    capture_probe_export((uint8_t *)csrc, cn, &ccount, &cline);
    if (ccount != 1) {
        fprintf(stderr, "capture probe FAILED: count=%llu (want count=1)\n", (unsigned long long)ccount);
        return 5;
    }

    /* Capture mutability must use the nearest scoped binding, not any same-named
       mutable binding elsewhere in the function. The inner `total` is immutable. */
    const char *cshadow =
        "def f(xs: darray[i64], flag: bool) -> i64:\n"
        "    total: mutable i64 = 0\n"
        "    if flag:\n"
        "        total: i64 = 1\n"
        "        r: i64 =\n"
        "            for x in xs |acc = 0, total| -> acc:\n"
        "                acc <- acc + total\n"
        "        return r\n"
        "    return total\n";
    size_t csn = 0; while (cshadow[csn]) csn++;
    uint64_t cshadow_count = 0; uint32_t cshadow_line = 0;
    capture_probe_export((uint8_t *)cshadow, csn, &cshadow_count, &cshadow_line);
    if (cshadow_count != 1) {
        fprintf(stderr, "capture shadow probe FAILED: count=%llu (want count=1)\n", (unsigned long long)cshadow_count);
        return 5;
    }

    /* Duplicate-declaration check: the checker must report a DuplicateDecl at the
       redefinition's line. `dup` is defined twice; the second def is on line 4, and
       exactly one duplicate must be reported (guards add_symbol's duplicate path). */
    const char *usrc =
        "def dup(a: int) -> int:\n"
        "    return a\n"
        "\n"
        "def dup(b: int) -> int:\n"
        "    return b\n";
    size_t un = 0; while (usrc[un]) un++;
    uint64_t ucount = 0; uint32_t uline = 0;
    dup_probe_export((uint8_t *)usrc, un, &ucount, &uline);
    if (ucount != 1 || uline != 4) {
        fprintf(stderr, "dup probe FAILED: count=%llu line=%u (want count=1 line=4)\n",
                (unsigned long long)ucount, uline);
        return 6;
    }

    /* Diagnostic wording/severity source-of-truth (diagnostic_message /
       diagnostic_severity). No end-to-end probe reads these, so guard them here:
       every kind's message must be non-empty, the two semantic kinds must be
       worded distinctly with the expected prefix (catches an arm swap), and all
       kinds are severity 1 (Error). */
    {
        char msg[6][128];
        size_t mlen[6];
        for (uint32_t k = 0; k < 6; k++) {
            mlen[k] = (size_t)diag_message_probe_export(k, (uint8_t *)msg[k], sizeof(msg[k]) - 1);
            msg[k][mlen[k]] = 0;
            if (mlen[k] == 0) {
                fprintf(stderr, "diag message probe FAILED: kind %u empty\n", k);
                return 7;
            }
            if (diag_severity_probe_export(k) != 1) {
                fprintf(stderr, "diag severity probe FAILED: kind %u not Error\n", k);
                return 7;
            }
        }
        if (strncmp(msg[0], "undefined identifier", 14) != 0) {
            fprintf(stderr, "diag message probe FAILED: UndefinedName wording=%s\n", msg[0]);
            return 7;
        }
        if (strncmp(msg[1], "duplicate declaration", 21) != 0) {
            fprintf(stderr, "diag message probe FAILED: DuplicateDecl wording=%s\n", msg[1]);
            return 7;
        }
    }

    /* Syntax-error folding: a malformed source must surface syntax diagnostics
       through check() (append_parse_errors folds them in; parse_error_kind maps
       ParseErrorKind -> DiagnosticKind). A function header missing its `:`
       yields (first) a SyntaxExpectedDeclaration finding (code 4). Asserting the
       code guards the mapping; asserting count>=1 guards the folding. */
    {
        const char *ssrc = "def f(a: int) -> int\n    return a\n";
        size_t sn = 0; while (ssrc[sn]) sn++;
        uint64_t scount = 0; uint32_t skind = 0;
        syntax_probe_export((uint8_t *)ssrc, sn, &scount, &skind);
        if (scount < 1 || skind != 4) {
            fprintf(stderr, "syntax probe FAILED: count=%llu first_kind=%u (want count>=1 first_kind=4)\n",
                    (unsigned long long)scount, skind);
            return 8;
        }
    }

    /* Hash-index collision path: a manually-seeded name_primary slot must read back
       as occupied, and an untouched hash must not. Guards against `hash_occupied`
       regressing to always-false, which would silently overwrite name_primary on a
       real hash collision instead of routing to name_overflow (see symbols.elisa). */
    if (hash_occupied_probe_export(0x1234) != 1 || hash_occupied_probe_empty_export(0x1234) != 0) {
        fprintf(stderr, "hash_occupied probe FAILED\n");
        return 5;
    }

    printf("%llu\n", (unsigned long long)unresolved);
    return 0;
}
EOF

# The header and the object each analyse the whole semantic layer and neither reads the
# other's output, so the header is emitted alongside the object instead of before it.
ELISACORE_ANALYSIS_BOOTSTRAP=0 "$ELISACORE_BIN" -emit header -o "$WORK/resolve_smoke.h" "$FIX" >/dev/null &
header_pid=$!
# The fixture holds the whole semantic layer. Optimising each partition on its own and keeping
# its object (as the Stage1 seed does) lets an edit to one file re-optimise only the partitions
# it changed, where a whole-module -O2 starts over.
ELISACORE_ANALYSIS_BOOTSTRAP=0 ELISACORE_PARALLEL_OPT=1 ELISACORE_PARALLEL_IR=1 \
    "$ELISACORE_BIN" -emit obj -permissive -O2 -o "$WORK/resolve_smoke.o" "$FIX" >/dev/null
wait "$header_pid"

source "$REPO_ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$WORK" "$REPO_ROOT"
link_flags=(-O2 -I "$WORK" "$WORK/driver.c" "$WORK/resolve_smoke.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -o "$WORK/run")
[[ "$(uname -s)" == "Darwin" ]] && link_flags=(-Wl,-undefined,dynamic_lookup "${link_flags[@]}")
[[ "$(uname -s)" == "Linux" ]] && link_flags=(-no-pie "${link_flags[@]}")
clang "${link_flags[@]}"

got="$("$WORK/run")"
if [[ "$got" != "3" ]]; then
	echo "resolve smoke FAILED: unresolved=$got (want 3)" >&2
	exit 1
fi
echo "resolve smoke OK: unresolved=3" >&2

# The symbol-collection probe (symbol_collection_probe.elisa) lives in the same object,
# so it needs only its own driver and link.
cat > "$WORK/symbols_driver.c" <<'EOF'
#include "resolve_smoke.h"
#include <stdint.h>
#include <stdio.h>

int main(void) {
    /* 9 source symbols include the duplicate add and a unique target/caller pair.
       Outputs four and five verify declaration and shadowed BindingIds. */
    const char *src =
        "def add(a: int) -> int:\n"
        "    return a\n"
        "\n"
        "struct P:\n"
        "    x: int\n"
        "\n"
        "module M:\n"
        "    def helper() -> int:\n"
        "        return 1\n"
        "    const K: int = 5\n"
        "\n"
        "def add(b: int) -> int:\n"
        "    return b\n"
        "\n"
        "def target() -> int:\n"
        "    return 7\n"
        "\n"
        "def caller() -> int:\n"
        "    return target()\n"
        "\n"
        "def shadowed(flag: bool) -> int:\n"
        "    value: int = 1\n"
        "    if flag:\n"
        "        value: int = 2\n"
        "        return value\n"
        "    return value\n";
    size_t n = 0; while (src[n]) n++;
    uint64_t syms = 0, dups = 0, stmts = 0, identities = 0, bindings = 0;
    sema_smoke_export((uint8_t *)src, n, &syms, &dups, &stmts, &identities, &bindings);
    printf("%llu %llu %llu %llu %llu\n", (unsigned long long)syms, (unsigned long long)dups, (unsigned long long)stmts, (unsigned long long)identities, (unsigned long long)bindings);
    return 0;
}
EOF
symbols_link_flags=(-O2 -I "$WORK" "$WORK/symbols_driver.c" "$WORK/resolve_smoke.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -o "$WORK/symbols_run")
[[ "$(uname -s)" == "Darwin" ]] && symbols_link_flags=(-Wl,-undefined,dynamic_lookup "${symbols_link_flags[@]}")
[[ "$(uname -s)" == "Linux" ]] && symbols_link_flags=(-no-pie "${symbols_link_flags[@]}")
clang "${symbols_link_flags[@]}"

read -r got_syms got_dups got_stmts got_identities got_bindings < <("$WORK/symbols_run")

# 9 source symbols, 1 duplicate, 10 statements across the body fixtures —
# the statement count exercises the typed `stmts` store across the region-poly return.
if [[ "$got_syms" != "9" || "$got_dups" != "1" || "$got_stmts" != "10" || "$got_identities" != "1" || "$got_bindings" != "1" ]]; then
	echo "symbol collection probe FAILED: symbols=$got_syms (want 9), duplicates=$got_dups (want 1), statements=$got_stmts (want 10), declaration IDs=$got_identities (want 1), binding IDs=$got_bindings (want 1)" >&2
	exit 1
fi

echo "symbol collection probe OK: symbols=$got_syms duplicates=$got_dups statements=$got_stmts declaration and shadowed binding IDs valid" >&2

# The type-table probe (type_table_probe.elisa) lives in the same object too.
cat > "$WORK/type_table_driver.c" <<'EOF'
#include "resolve_smoke.h"
#include <stdint.h>
#include <stdio.h>

int main(void) {
    const char *src =
        "def probe(p: dict[cstr, i64], q: (first: i64, second: i64)) -> void:\n"
        "    a: (first: i64, second: i64) = (1, 2)\n"
        "    b: darray[i64] = []\n"
        "    c: bool? = null\n"
        "    d: u8& = zeroed\n"
        "    e: dict[cstr, i64] = {}\n"
        "    f: i64[3] = [1, 2, 3]\n"
        "    g: darray[i64]? = null\n"
        "    h: Box[i64] = zeroed\n";
    size_t n = 0; while (src[n]) n++;
    uint64_t passed = 0, total = 0;
    type_table_smoke_export((uint8_t *)src, n, &passed, &total);
    printf("%llu %llu\n", (unsigned long long)passed, (unsigned long long)total);
    return 0;
}
EOF
type_table_link_flags=(-O2 -I "$WORK" "$WORK/type_table_driver.c" "$WORK/resolve_smoke.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -o "$WORK/type_table_run")
[[ "$(uname -s)" == "Darwin" ]] && type_table_link_flags=(-Wl,-undefined,dynamic_lookup "${type_table_link_flags[@]}")
[[ "$(uname -s)" == "Linux" ]] && type_table_link_flags=(-no-pie "${type_table_link_flags[@]}")
clang "${type_table_link_flags[@]}"

OUT="$("$WORK/type_table_run")"
read -r PASSED TOTAL <<<"$OUT"

# 18 checks in the fixture; every one must pass, and the probe must be found at all.
if [[ "$TOTAL" != "18" || "$PASSED" != "$TOTAL" ]]; then
  echo "type-table probe FAILED: passed=$PASSED total=$TOTAL (expected 18/18)" >&2
  exit 1
fi
echo "type-table probe OK: $PASSED/$TOTAL structural checks" >&2

# The captured-loop view and index controls (semantic_pass_units/{loop_view,index}_probe.elisa).
cat > "$WORK/loop_view_driver.c" <<'EOF'
#include "resolve_smoke.h"
#include <stdint.h>
#include <stdio.h>

int main(void) {
    uint64_t passed = 0;
    loop_view_probe_export(&passed);
    printf("%llu ", (unsigned long long)passed);
    index_probe_export(&passed);
    printf("%llu\n", (unsigned long long)passed);
    return 0;
}
EOF
loop_view_link_flags=(-O2 -I "$WORK" "$WORK/loop_view_driver.c" "$WORK/resolve_smoke.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" -o "$WORK/loop_view_run")
[[ "$(uname -s)" == "Darwin" ]] && loop_view_link_flags=(-Wl,-undefined,dynamic_lookup "${loop_view_link_flags[@]}")
[[ "$(uname -s)" == "Linux" ]] && loop_view_link_flags=(-no-pie "${loop_view_link_flags[@]}")
clang "${loop_view_link_flags[@]}"
loop_view_passed="$("$WORK/loop_view_run")" || loop_view_passed="failed"
if [[ "$loop_view_passed" != "3 2" ]]; then
  echo "loop view and index probes FAILED: $loop_view_passed (want 3 and 2 controls passed)" >&2
  exit 1
fi
echo "loop view and index probes OK: 3 and 2 controls passed" >&2

# REGRESSION (memory-safety): a loop-capture accumulator initialized by a CALL —
# `while i > 0 |i = f(n)|:`. The parser helper that recorded the accumulator also took the
# `captures` darray, so it had TWO regionless-ref container params. The region-adoption
# that keeps a pushed region-VALUED result alive in the caller's region only fires for a
# SINGLE-container void grower (soundness gate in analyzer_region_param_inference.go), so
# adoption was skipped: the initializer `Expr`'s payload (a call's `arguments` darray)
# landed in the helper's auto region and was freed on return. The resolver then walked a
# dangling `arguments` and read a GARBAGE child handle, indexing the AoS store out of
# bounds -- SIGSEGV under -O2, a bounds trap under -O0.
#
# It was layout-dependent, which is why it hid: `|i = name|` (no container payload) and
# `|i = f()|` (empty arg list) never crashed, and adding an unrelated `def` to the file
# made it vanish. It surfaced only as a whole-program self-resolve crash over 12+ files.
# Assert the resolver SURVIVES; the unresolved count is not what is under test.
for src in \
	'def f(n: usize) -> usize:\n    while i > 0 |i: usize = nosuchfn(n)|:\n        i <- i - 1\n    return i\n' \
	'def f(n: usize) -> usize:\n    for k in 0..<3 |i: usize = nosuchfn(n, n)|:\n        i <- i - 1\n    return i\n'
do
	printf "%b" "$src" > "$WORK/capture_uaf.elisa"
	"$WORK/run" "$WORK/capture_uaf.elisa" >/dev/null 2>&1
	rc=$?
	if [[ "$rc" -ne 0 ]]; then
		echo "resolve smoke FAILED: resolver crashed (rc=$rc) on a loop-capture accumulator initialized by a call" >&2
		exit 1
	fi
done
echo "resolve smoke OK: loop-capture call initializers resolve without a dangling payload" >&2

# Self-resolve diagnostic: run the resolver over the frontend's OWN source —
# WHOLE-PROGRAM (the frontend include graph expanded into one symbol table), so
# cross-file and module-qualified references (`Lexer::foo`, `Ast::Node`) resolve.
# This dogfooding measurement drove the resolver to ~zero (788 per-file -> 5):
# modeling cross-file modules, struct-literal field labels (labels are selectors,
# not references), and seeding language builtins. It now reads 0.
# GATING on a budget ceiling (RESOLVE_SELF_MAX, default 0) to lock in the result.
# The frontend calls a few libc externs (getenv, ...) that the STD declares, not
# the frontend itself. Concatenating only src/lexer|parser|semantic therefore
# reports those calls as unresolved -- a fact about this file list, not about the
# resolver. debug_referee.elisa declares getenv; collections.elisai declares
# arena_free, used by frontend_parse to release parser scratch. Include the real
# runtime interfaces so this counts missing references rather than omitted inputs.
# The runtime string helpers (string_view_slice, ...) have no interface file, and
# resolving their bodies would count the runtime's own references, so declare them:
# one `extern` per top-level `def` signature, generated from the real file so it
# cannot drift. Without it this read 5 -- every one a string_view_slice call in
# check_uninitialized_zeroed.elisa, once misfiled as file-boundary artifacts.
RUNTIME_STRINGS_IFACE="$WORK/runtime_strings.elisai"
sed -nE 's/^def ([A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\(.*\)( -> .*)?):$/extern \1/p' \
	"$REPO_ROOT/elisacore_std/elisacore_runtime_strings.elisa" \
    "$REPO_ROOT/elisacore_std/elisacore_runtime_string_views.elisa" > "$RUNTIME_STRINGS_IFACE"
# The parser keeps synthesized names alive with the runtime prelude's `alloc_perm`
# (parser_stmt_machine.elisa). Declare only the prelude entry points the frontend calls,
# generated from their real definitions: the rest of the prelude names runtime-internal
# types whose bodies are not part of this measurement.
sed -nE 's/^def (alloc_perm\(.*\)( -> .*)?):$/extern \1/p' \
	"$REPO_ROOT/elisacore_std/elisacore_runtime_prelude.elisa" >> "$RUNTIME_STRINGS_IFACE"
# Runtime functions used by semantic_parallel are declared from their source.
sed -nE '/^extern memcmp\(/p' "$REPO_ROOT/elisacore_std/elisacore_runtime_prelude.elisa" >> "$RUNTIME_STRINGS_IFACE"
sed -nE 's/^[[:space:]]*def ((perf_cores|pool_new|pool_shutdown)\(.*\)( -> .*)?):$/extern \1/p' \
    "$REPO_ROOT/elisacore_std/elisacore_runtime_concurrency.elisa" \
    "$REPO_ROOT/elisacore_std/elisacore_concurrency_pool.elisa" | sort -u >> "$RUNTIME_STRINGS_IFACE"
sed -nE 's/^def (sview_basename\(.*\) -> sview):$/extern \1/p' \
    "$REPO_ROOT/elisacore_std/elisacore_runtime_string_path_views.elisa" >> "$RUNTIME_STRINGS_IFACE"
# Some included files are indented fragments of the surrounding declaration.
# Expand each include at its source position and visit each file only once.
frontend="$WORK/frontend.elisa"
self_files="$(python3 - "$REPO_ROOT/src/semantic/semantic.elisa" "$frontend" <<'PY'
import re
import sys
from pathlib import Path

include = re.compile(r'^[ \t]*(?:#\s*)?include[ \t]+"([^"]+)"[ \t]*$')
seen = set()

def expand(path, output):
    path = path.resolve()
    if path in seen:
        return
    seen.add(path)
    with path.open(encoding="utf-8") as source:
        for line in source:
            match = include.fullmatch(line.rstrip("\n"))
            if match:
                expand(path.parent / match[1], output)
            else:
                output.write(line if line.endswith("\n") else line + "\n")

with Path(sys.argv[2]).open("w", encoding="utf-8") as output:
    expand(Path(sys.argv[1]), output)
print(len(seen))
PY
)" || exit 1
self_result="$("$WORK/run" "$frontend" "$REPO_ROOT/elisacore_std/debug_referee.elisa" \
    "$REPO_ROOT/elisacore_std/collections.elisai" "$RUNTIME_STRINGS_IFACE")" || exit 1
read -r self_unresolved _ <<<"$self_result"
if ! [[ "$self_unresolved" =~ ^[0-9]+$ ]]; then
	echo "resolve self-resolve FAILED: invalid probe result: $self_result" >&2
	exit 1
fi
echo "resolve self-resolve: $self_unresolved unresolved across $self_files frontend files (whole-program)" >&2
if [[ "$self_unresolved" -gt "${RESOLVE_SELF_MAX:-0}" ]]; then
	echo "resolve self-resolve FAILED: $self_unresolved > RESOLVE_SELF_MAX=${RESOLVE_SELF_MAX:-0}" >&2
	echo "  test/parity/semantic_analysis/name_resolution_and_scopes/check_self_hostable.sh names them" >&2
	exit 1
fi
