#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A large program is checked and turned into code in two processes at the same time
# (src/driver/host/generation_process.elisa). Nothing may show that: the output, the messages and
# their order, the exit status and an output that was there before must be those of one process.
# ELISA_STAGE1_CHECK_BESIDE_GENERATION chooses between the two for these small programs.
#
# Usage: test/parity/driver_and_tooling/emit_parity/check_beside_generation_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/check-beside-generation.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT
fail() { echo "check beside generation smoke FAIL: $*" >&2; exit 1; }
mkdir "$work/0" "$work/1"

cat > "$work/good.elisa" <<'EOF'
def twice(number: i32) -> i32:
    number * 2
def main() -> i32:
    twice(3) - 6
EOF
# Accepted with a warning.
cat > "$work/warned.elisa" <<'EOF'
def main() -> i32:
    values: mutable darray[i32] = []
    for number in 0..<4 |values|:
        values.push(number.i32())
    values[0]
EOF
# The check refuses this one.
cat > "$work/refused.elisa" <<'EOF'
def main() -> i32:
    number: mutable u8 = 0
    number <- 300
    unknown_name + number
EOF
# The check accepts this one, and its link fails.
cat > "$work/unlinked.elisa" <<'EOF'
extern a_function_that_nothing_defines() -> i32
def main() -> i32:
    a_function_that_nothing_defines()
EOF

# compiled BESIDE PROGRAM ARGUMENTS...: leaves the output, the messages and the status in $work/BESIDE,
# over those of the compile before.
compiled() {
    local beside="$1" program="$2" status=0
    shift 2
    echo "what was there" > "$work/output"
    ELISA_STAGE1_CHECK_BESIDE_GENERATION="$beside" ELISA_STAGE1_TIMINGS=1 \
        "$ELISAC" "$@" -o "$work/output" "$work/$program.elisa" > "$work/$beside/out" 2> "$work/$beside/all" || status=$?
    echo "$status" > "$work/$beside/status"
    # A failed link takes the old output away.
    if [ -e "$work/output" ]; then cp "$work/output" "$work/$beside/output"; else echo "no output" > "$work/$beside/output"; fi
    ls -A "$work" > "$work/$beside/files"
    ls -l "$work/output" 2>/dev/null | cut -d' ' -f1 >> "$work/$beside/files" || true
    grep -v '^stage1-timing\|^stage1-counter' "$work/$beside/all" > "$work/$beside/messages" || true
    grep '^stage1-timing' "$work/$beside/all" > "$work/$beside/phases" || true
}

# alike EXPECTED PROGRAM ARGUMENTS...: both ways give the same, and the status is as EXPECTED.
alike() {
    local expected="$1" program="$2" part
    shift 2
    compiled 0 "$program" "$@"
    compiled 1 "$program" "$@"
    for part in status messages out output files; do
        cmp -s "$work/0/$part" "$work/1/$part" || {
            diff "$work/0/$part" "$work/1/$part" | head -5 >&2 || true
            fail "$program $*: the $part differs"
        }
    done
    case "$expected" in
        accepted) [ "$(cat "$work/1/status")" = 0 ] || fail "$program $*: status $(cat "$work/1/status")" ;;
        *) [ "$(cat "$work/1/status")" != 0 ] || fail "$program $*: was not refused"
           [ -s "$work/1/messages" ] || fail "$program $*: was refused without a message" ;;
    esac
}

alike accepted good -emit obj -O0
alike accepted good -emit obj -O2
alike accepted good -O2
alike accepted good -emit exe -O2
alike accepted warned -emit obj -O2
alike refused refused -emit obj -O2
if ls -d "$work"/output.unchecked-* 2>/dev/null; then fail "a refused program left its scratch folder"; fi
grep -q "what was there" "$work/1/output" || fail "a refused program changed the output"
alike refused refused -emit exe -O2
alike refused unlinked -emit exe -O2

# Whether two processes ran at all: the phases of both arrive, those of the check first.
compiled 1 good -emit obj -O2
grep -q 'wait-for-check' "$work/1/phases" || fail "the code generator gave no phases"
check_line="$(grep -n ' semantic\( \|$\)' "$work/1/phases" | head -1 | cut -d: -f1)"
generation_line="$(grep -n 'llvm-ir-generation' "$work/1/phases" | head -1 | cut -d: -f1)"
[ -n "$check_line" ] && [ -n "$generation_line" ] || fail "a phase is missing: $(cat "$work/1/phases")"
[ "$check_line" -lt "$generation_line" ] || fail "the messages of the code generator came before the check's"

# The parts of the check take turns where fewer may run at once than there are, and the small checks
# share the threads: neither number may show. A setting that is no number counts as none.
for program in warned refused; do
    compiled 1 "$program" -emit obj -O2
    for part in status messages output; do mv "$work/1/$part" "$work/0/$part"; done
    for share in PARTS=0 PARTS=1 PARTS=2 PARTS=6 PARTS=7 PARTS=many THREADS=0 THREADS=1 THREADS=2; do
        export "ELISA_STAGE1_CHECK_$share"
        compiled 1 "$program" -emit obj -O2
        unset "ELISA_STAGE1_CHECK_${share%=*}"
        for part in status messages output; do
            cmp -s "$work/0/$part" "$work/1/$part" || fail "$program with ELISA_STAGE1_CHECK_$share: the $part differs"
        done
        if grep "part_out_of_turn" "$work/1/all" >&2; then fail "$program with ELISA_STAGE1_CHECK_$share: a place was lost"; fi
    done
done

sleep 1
if ps -A -o args= | grep -F "$work/" | grep -v grep; then fail "a process outlived its compile"; fi
echo "check beside generation smoke OK"
