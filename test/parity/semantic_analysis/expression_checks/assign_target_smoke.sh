#!/usr/bin/env bash
# `<-` on a bare undeclared name reports the specific "undefined assignment
# target" (parity with stage0), distinct from a plain undefined reference. A
# `<-` on a declared-mutable local is fine. 0 findings across frontend+stdlib
# (whose globals all resolve within that self-contained set).
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fail() { echo "assign-target smoke FAIL: $1" >&2; exit 1; }

# 1. `<-` on an undeclared name is flagged specifically.
out=$(printf 'def f() -> i64:\n    x <- 5\n    return x\n' | "$RPT")
grep -q "undefined assignment target \"x\" (use = to introduce a new local; <- requires an existing mutable target)" <<< "$out" || fail "not flagged: $out"

# 2. `<-` on a declared-mutable local is fine.
out=$(printf 'def f() -> i64:\n    x: mutable i64 = 0\n    x <- 5\n    return x\n' | "$RPT")
grep -q "undefined assignment target" <<< "$out" && fail "false positive on declared mutable: $out"

# 2b. `<-` to an immutable const is rejected; to a `global mutable` is fine.
out=$(printf 'const K: i64 = 5\ndef f() -> i64:\n    K <- 10\n    return K\n' | "$RPT")
grep -q "cannot assign to immutable local \"K\"" <<< "$out" || fail "const write not flagged: $out"
out=$(printf 'global mutable G: i64 = 0\ndef f() -> i64:\n    G <- 10\n    return G\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" && fail "false positive on global mutable write: $out"

# 2c. assigning to a call result is an invalid assignment target.
out=$(printf 'def g() -> i64:\n    return 1\ndef f() -> i64:\n    g() <- 5\n    return 1\n' | "$RPT")
grep -q "invalid assignment target" <<< "$out" || fail "call-target assign not flagged: $out"

# 2d. a compound assign to an undeclared name is an undefined assignment target.
out=$(printf 'def f() -> i64:\n    y += 1\n    return 1\n' | "$RPT")
grep -q "undefined assignment target \"y\"" <<< "$out" || fail "compound-assign undeclared not flagged: $out"

# 2e. Read-only view and string-derived places cannot be written through.
out=$(printf 'def f(src: mutable darray[i64]&) -> void:\n    ro: view[i64] = src[0:2]\n    ro[0] <- 1\n' | "$RPT")
grep -q "cannot assign to read-only view index result" <<< "$out" || fail "readonly view index not flagged: $out"
for half in left right; do
    out=$(printf 'def f(src: mutable view[i64]) -> void:\n    pair: mutable SplitView[i64] = src.split_at(1)\n    pair.%s[0] <- 1\n' "$half" | "$RPT")
    grep -q "cannot assign to read-only view index result" <<< "$out" || fail "writable split half $half: $out"
done
out=$(printf 'def f(src: mutable darray[i64]&) -> void:\n    rw: mutable view[i64] = src[0:2]\n    rw[0] <- 1\n' | "$RPT")
grep -q "cannot assign to read-only view index result" <<< "$out" && fail "mutable view index false positive: $out"
out=$(printf 'def f(text: cstr[row], view: sview) -> void:\n    text[0] <- 1\n    view[0] <- 1\n    text.len <- 1\n' | "$RPT")
grep -q "cannot assign to string index" <<< "$out" || fail "string index not flagged: $out"
grep -q "cannot assign to string view index" <<< "$out" || fail "string view index not flagged: $out"
grep -q "field \"len\" is immutable" <<< "$out" || fail "string len field not flagged: $out"

# 2f. Writable capability cannot be laundered through a mutable view or loop binder.
out=$(printf 'def f(src: darray[i64]&) -> void:\n    v: mutable view[i64] = src[0:2]\n' | "$RPT")
grep -q "cannot create a mutable view from a read-only source" <<< "$out" || fail "mutable view provenance not flagged: $out"
out=$(printf 'def f(src: mutable darray[i64]&) -> void:\n    v: mutable view[i64] = src[0:2]\n' | "$RPT")
grep -q "cannot create a mutable view" <<< "$out" && fail "mutable source provenance false positive: $out"
out=$(printf 'def f(src: mutable darray[i64]&) -> void:\n    v: view[i64] = src[0:2]\n    for mutable e in v:\n        e <- e + 1\n' | "$RPT")
grep -q "mutable iteration requires a writable view" <<< "$out" || fail "readonly mutable iteration not flagged: $out"

# 3. 0 findings across frontend + stdlib (self-contained resolution set).
#
# Scanned one DIRECTORY at a time, not one file at a time. A `global mutable` is declared in
# one part file and assigned in its siblings — they are all `include`d into the same unit, so
# per-file scanning reports an "undefined assignment target" for every such write even though
# the unit resolves. Per-directory is both closer to what the compiler actually sees and still
# catches the thing this guards: a `<-` to a name nothing in the unit declares.
# Each area of the compiler is read as one program, its subfolders included: a global one
# file of src/driver declares may be written in another folder of src/driver. The files
# directly inside src/ and the standard library are read as programs of their own.
area_sources() {
  if [[ "$1" == "$REPO_ROOT/src" ]]; then
    find "$1" -maxdepth 1 -name '*.elisa' | sort
  else
    find "$1" -name '*.elisa' | sort
  fi
}
t=0
while IFS= read -r d; do
  sources=()
  while IFS= read -r source; do sources+=("$source"); done < <(area_sources "$d")
  [[ ${#sources[@]} -gt 0 ]] || continue
  if ! report=$(set -o pipefail; cat "${sources[@]}" | "$RPT"); then
    fail "reporter failed while scanning $d"
  fi
  c=$(grep -cE "undefined assignment target|invalid assignment target" <<< "$report" || true)
  t=$((t + c))
done < <({ echo "$REPO_ROOT/src"; echo "$REPO_ROOT/elisacore_std"; find "$REPO_ROOT/src" -mindepth 1 -maxdepth 1 -type d; } | sort)
[ "$t" -eq 0 ] || fail "$t assignment-target findings across frontend+stdlib"

echo "assign-target smoke OK: flags undeclared <-/compound, call-target, const write; silent on declared-mutable + global mutable; 0 across frontend+stdlib"
