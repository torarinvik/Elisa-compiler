# Sourced by the smokes that check where values are built: the owner that their programs share,
# and what runs a program or expects it to be refused. The caller sets SMOKE, its name.
#
# Freed memory often keeps its bytes, so every program runs with the allocator told to
# overwrite what is freed (MallocScribble on macOS, MALLOC_PERTURB_ with glibc).
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/placement.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "$SMOKE FAIL: $1" >&2; exit 1; }

# The owner and the checks that every program below uses.
cat > "$work/prelude" <<'PROGRAM'
include "std:collections.elisa"

error Bad:
    Worse

struct Row:
    items: mutable darray[i64]

struct Holder:
    memory: owned region
    numbers: mutable darray[i64] @memory
    row: mutable Row @memory
    rows: mutable darray[Row] @memory
    table: mutable dict[i64, Row] @memory

def opened() -> Holder:
    region memory(4096)
    Holder{memory: move memory, numbers: [], row: Row{items: []}, rows: [], table: {}}

# Allocates enough to reuse what was freed.
def scribble() -> bool can[Memory.Allocate, Abort.Panic]:
    scratch: darray[i64] = [-7 for _ in 0..<30000]
    all value in scratch where value == -7

def counted(count: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    [index for index in 0..<count]

def good(values: darray[i64]&) -> bool can[Abort.Panic]:
    values.count == 100 and (all index in 0..<100 where values[index] == index.i64())

PROGRAM

# Builds the prelude and standard input at -O0 and -O2 and expects exit status 0.
runs() {
  local name="$1" level status
  cat "$work/prelude" - > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 "$work/$name" || status=$?
    [ "$status" -eq 0 ] || fail "$name $level: exited $status, expected 0"
  done
}

# Expects the prelude and standard input to be refused with a message that contains the given text.
refused() {
  local name="$1" expected="$2"
  cat "$work/prelude" - > "$work/$name.elisa"
  if "$ELISAC" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/log" 2>&1; then fail "$name: accepted"; fi
  grep -qF "$expected" "$work/log" || fail "$name: wrong message: $(grep -v warning "$work/log" | head -1)"
}
