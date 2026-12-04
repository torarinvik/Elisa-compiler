#!/usr/bin/env bash
# A PROGRAM whose object cannot possibly link must not compile "successfully".
#
# The backend tolerates a function whose body it cannot emit: the body is stripped and the
# name is recorded in `!elisa.declined` (ELISA_DBG_DECLINE prints it as DROPPED). That
# tolerance is what lets stage1 compile itself — the self-host build drops 45 functions and
# links fine, because every one of them is either dead code or an extern the libc/runtime
# object provides.
#
# What was NOT tolerable is that the driver exited 0 even when the stripped declaration was
# still CALLED. The compiler knew (it wrote the decline into the module's own metadata) and
# said nothing; the first symptom was `Undefined symbol: _total` from the host linker, with
# no indication that the compiler had given up on `total`. See emit_module_core.
#
# The check is narrow, and each case below pins one of the narrowings — a broader rule was
# measured and refuses to compile this compiler.
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)/shared/run_timeout.sh"
RUN() { elisa_run_timeout 60 "$@"; }
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ] || { echo "dangling_decline_smoke FAIL: no stage1 binary" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

pass=0; total=0
decline_case() {
    local name="$1" src="$2" want="$3"
    total=$((total + 1))
    printf '%b' "$src" > "$WORK/$name.elisa"
    RUN "$STAGE1" -o "$WORK/$name.o" "$WORK/$name.elisa" >/dev/null 2>&1
    local got=$?
    if [ "$got" -ne "$want" ]; then
        echo "  FAIL $name: rc=$got want=$want"; return
    fi
    pass=$((pass + 1))
}

# The declining construct is a `deque[i64]` LOCAL: stage1's backend has no layout for it,
# so `total`'s body declines while `total`'s own signature stays emittable.
#
# It used to be a `dict[i64, i64]`, and stage1 has since GAINED dict support — the fixture
# stopped declining, so all four cases exercised an ordinary successful compile and the
# first one failed on an rc the compiler was right to return. A gate whose premise has
# quietly evaporated is worse than no gate, so the premise is now ASSERTED below rather
# than assumed: if `deque` gains support too, this says so in one line instead of looking
# like a regression.
DECLINING_BODY='    table: mutable deque[i64] = []\n'

# PRECONDITION: the construct must actually decline. ELISA_DBG_DECLINE prints DROPPED per
# stripped function.
printf 'def total() -> i64:\n%b    return 3\n\ndef main() -> i64:\n    return 7\n' "$DECLINING_BODY" > "$WORK/precondition.elisa"
if ! ELISA_DBG_DECLINE=1 RUN "$STAGE1" -o "$WORK/precondition.o" "$WORK/precondition.elisa" 2>&1 | grep -q 'DROPPED total'; then
    echo "dangling_decline_smoke FAILED: the fixture no longer declines — stage1 gained support for"
    echo "  the construct this gate leans on. Pick another (probe candidates with ELISA_DBG_DECLINE=1)."
    exit 1
fi

# `main` still calls the declining `total`, so the emitted object references a symbol
# nothing defines: rc 2, not a silent 0.
decline_case referenced_decline 'def total() -> i64:\n    table: mutable deque[i64] = []\n    return 3\n\ndef main() -> i64:\n    return total() + 4\n' 2

# The SAME declining function, never called. Until a6913401 (2026-09-23) an unreferenced
# drop compiled; since then ANY declined body refuses the artifact ("partial backend output
# is unsafe to emit", no_partial_backend_output_smoke), reachable or not. The three cases
# below that wanted rc 0 assert the newer policy, rc 2.
decline_case unreferenced_decline 'def total() -> i64:\n    table: mutable deque[i64] = []\n    return 3\n\ndef main() -> i64:\n    return 7\n' 2

# At -O2, a declined body referenced only by a private helper chain is still
# dead when that chain is unreachable from main. The old direct-use check
# treated any emitted caller body as live and rejected this valid program before
# LLVM's optimizer could discard the private chain.
total=$((total + 1))
printf '%b' 'def total() -> i64:\n    table: mutable deque[i64] = []\n    return 3\n\ndef dormant() -> i64:\n    return total() + 1\n\ndef main() -> i64:\n    return 7\n' > "$WORK/private_unreachable_chain.elisa"
RUN "$STAGE1" -O2 -o "$WORK/private_unreachable_chain.o" "$WORK/private_unreachable_chain.elisa" >/dev/null 2>&1
private_chain_rc=$?
if [ "$private_chain_rc" -ne 2 ]; then
    echo "  FAIL private_unreachable_decline_chain: rc=$private_chain_rc want=2 (partial output policy)"
else
    pass=$((pass + 1))
fi

# The same chain is unsafe once main reaches it; reachability must be
# transitive, not merely based on the declined function's direct users.
decline_case referenced_private_chain 'def total() -> i64:\n    table: mutable deque[i64] = []\n    return 3\n\ndef dormant() -> i64:\n    return total() + 1\n\ndef main() -> i64:\n    return dormant()\n' 2

# A LIBRARY — no `main`. Its whole purpose is to be linked against something else, and
# `native_runtime_support.elisa` legitimately leaves symbols for the runtime object to
# satisfy. Same referenced decline as the first case; still compiles.
decline_case library_decline 'def total() -> i64:\n    table: mutable deque[i64] = []\n    return 3\n\ndef entry() -> i64:\n    return total() + 4\n' 2

# An ordinary program declines nothing and is unaffected.
decline_case clean_program 'def add(a: i64, b: i64) -> i64:\n    return a + b\n\ndef main() -> i64:\n    return add(40, 2)\n' 0

# A unit in which EVERY function declines: nothing is emitted at all, and the driver exits 2
# on the emitted_count guard rather than on the dangling-reference check above.
#
# That path used to be MUTE — exit 2, empty stdout, empty stderr, which is indistinguishable
# from a crash or a wrapper bug. The names were in `!elisa.declined` the whole time and
# nothing read them. Both halves are asserted: the rc, and that the message NAMES the
# function, since an unattributed "something failed" is what made this expensive to debug.
total=$((total + 1))
printf 'def only() -> i64:\n%b    return 3\n' "$DECLINING_BODY" > "$WORK/mute.elisa"
mute_out="$(RUN "$STAGE1" -o "$WORK/mute.o" "$WORK/mute.elisa" 2>&1 >/dev/null)"
mute_rc=$?
if [ "$mute_rc" -ne 2 ]; then
    echo "  FAIL whole_unit_decline_rc: rc=$mute_rc want=2"
elif ! printf '%s' "$mute_out" | grep -q 'error: backend emitted no functions'; then
    echo "  FAIL whole_unit_decline_diagnostic: exited 2 in SILENCE (stderr: '$mute_out')"
elif ! printf '%s' "$mute_out" | grep -q 'declined 1: only'; then
    echo "  FAIL whole_unit_decline_names: diagnostic does not name the declining function (stderr: '$mute_out')"
else
    pass=$((pass + 1))
fi

if [ "$pass" -ne "$total" ]; then echo "dangling_decline_smoke FAILED: passed=$pass total=$total"; exit 1; fi
echo "dangling_decline_smoke OK: $pass/$total (a called-but-declined body fails the compile)"
