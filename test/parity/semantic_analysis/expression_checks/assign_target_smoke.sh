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

# A conversion borrows its original storage, including through aliases and helpers.
out=$("$RPT" < "$REPO_ROOT/test/differential/cases/views_and_references/binary_roundtrip.elisa")
[[ "$out" == $'P 0\nD 0' ]] || fail "binary round trip: $out"
out=$(printf 'def valid(v: view[u8]) -> view[u32]?:\n    alias = v[0:4]\n    alias.binary_view[u32]()\n' | "$RPT")
[[ "$out" == $'P 0\nD 0' ]] || fail "caller-owned slice: $out"
out=$(printf 'def forward(v: view[u8]) -> view[u32]?:\n    v.binary_view[u32]()\ndef invalid() -> view[u32]?:\n    local: u8[4] = [1,2,3,4]\n    forward(local[0:4])\n' | "$RPT")
grep -q "function-local storage" <<< "$out" || fail "escaping binary view: $out"
out=$(printf 'def invalid(v: view[u8]) -> void:\n    if v.binary_view[u32]() is words:\n        words[0] <- 2\n' | "$RPT")
grep -q "cannot assign to read-only" <<< "$out" || fail "optional binary view write: $out"
for expr in 'binary_view(v)' 'binary_bytes(v, v)' 'binary_view[u32&](v)' 'v.binary_view[bool]()'; do
    out=$(printf 'def invalid(v: view[u8]) -> void:\n    _ = %s\n' "$expr" | "$RPT")
    grep -Eq 'expects one|padding-free' <<< "$out" || fail "invalid conversion $expr: $out"
done
out=$(printf '@fixed_layout\nstruct Padded:\n    first: u8\n    second: u32\ndef invalid(v: view[Padded]) -> view[u8]:\n    v.binary_bytes()\n' | "$RPT")
grep -q 'padding-free' <<< "$out" || fail "padding exposed: $out"

for field in 'u8[3]' 'bool[3]'; do
    out=$(printf '@fixed_layout\nstruct Block:\n    words: %s\n    tag: u16\ndef inspect(data: view[u8]) -> view[Block]?:\n    binary_view[Block](data)\n' "$field" | "$RPT")
    grep -q 'padding-free' <<< "$out" || fail "invalid inline array accepted ($field): $out"
done

# Unwrapping a binary view keeps the original storage dependency.
for conversion in 'binary_view[u32](binary_bytes(storage[0:2]))' 'storage[0:2].binary_bytes().binary_view[u32]()'; do
    program="def inspect(storage: mutable darray[u32]&) -> i32 can[Memory.Allocate, Abort.Panic]:
    data = get $conversion else return 1"
    out=$(printf '%s\n    data[0].i32()\n' "$program" | "$RPT")
    [[ "$out" == $'P 0\nD 0' ]] || fail "valid binary borrow rejected: $out"
    out=$(printf '%s\n    storage.push(7)\n    data[0].i32()\n' "$program" | "$RPT")
    grep -Fq 'storage dependency facts were invalidated' <<< "$out" || fail "binary borrow lost after get: $out"
done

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
# A prefix permits replacing the field. A type qualifier permits element writes.
for field in 'values: mutable view[i64]' 'values: (mutable view[i64])' 'mutable values: mutable view[i64]'; do
    out=$(printf 'struct Rows:\n    %s\ndef f(r: mutable Rows&) -> void:\n    r.values[0] <- 1\n' "$field" | "$RPT")
    [[ "$out" == $'P 0\nD 0' ]] || fail "writable elements in $field: $out"
done
for field in 'mutable values: view[i64]' 'values: mutable (view[i64])'; do
    out=$(printf 'struct Rows:\n    %s\ndef f(r: mutable Rows&, src: view[i64]) -> void:\n    r.values <- src\n' "$field" | "$RPT")
    [[ "$out" == $'P 0\nD 0' ]] || fail "replaceable field in $field: $out"
    out=$(printf 'struct Rows:\n    %s\ndef f(r: mutable Rows&) -> void:\n    r.values[0] <- 1\n' "$field" | "$RPT")
    grep -q "cannot assign to read-only view index result" <<< "$out" || fail "read-only field elements in $field: $out"
done
out=$(printf 'struct Rows:\n    values: mutable view[i64]\ndef f(r: mutable Rows&, src: mutable view[i64]) -> void:\n    r.values <- src\n' | "$RPT")
grep -q 'field "values" is immutable' <<< "$out" || fail "immutable view field: $out"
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
grep -q "variable \"v\" expects mutable view\[i64\], got view\[i64\]" <<< "$out" || fail "mutable view provenance not flagged: $out"
out=$(printf 'def f(src: mutable darray[i64]&) -> void:\n    v: mutable view[i64] = src[0:2]\n' | "$RPT")
grep -q "expects mutable view" <<< "$out" && fail "mutable source provenance false positive: $out"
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
