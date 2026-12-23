#!/usr/bin/env bash
# The gate's sharding must not lose or repeat a program, and its dispatcher must start the
# longest checks first.
#
# 1. For every shard count a sweep declares (`# gate-shards: N`), and for four times that
#    count (what a wide pool runs), the shards of regression_sweep together hold every
#    program of the unsharded sweep exactly once.
#    gate_shard.sh, which the other sweeps use, deals lines and NUL-separated paths the same
#    way, and a shard that holds nothing ends its check as a pass.
# 2. The shards of the malformed-input fuzz hold every mutant exactly once, unchanged.
# 3. gate_dispatch.py on one worker runs checks in order of their recorded time and estimates
#    a shard never measured alone from its whole sweep.
# 4. gate_dispatch.py with a memory budget starts a check only while the running checks'
#    peaks leave room for it, and starts a shorter check before a blocked longer one only
#    when that leaves the longer one its memory.
# 5. Under low available memory it stops the check started last and runs it again later.
# 6. A wide pool multiplies a sweep's declared split, but never past the cap the sweep declares
#    (`# gate-shards: N, at most M`), and a sampled run (ELISA_GATE_SWEEP_SAMPLE) runs one shard,
#    split into one smaller shard per pool worker that together hold what it holds.
# 7. While the shared reporter is built, only checks whose script says it never uses it
#    (`# gate-reporter: none`) start, on one worker fewer; the others wait for its status, and
#    none of them starts when its build fails.
# 8. A check that skipped itself is recorded as skipped, not as passed.
set -uo pipefail
# A gate that runs this smoke may sample or scale its own sweeps, or be building its reporter;
# each case below sets what it tests.
unset ELISA_GATE_SHARD ELISA_GATE_SHARD_SCALE ELISA_GATE_NO_SHARDS ELISA_GATE_SWEEP_SAMPLE ELISA_GATE_REPORTER_STATUS
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failed=0
fail() { echo "  FAIL $*"; failed=$((failed + 1)); }

# 1. regression_sweep partitions the sweep.
sweep_list() {
    (
        export ELISA_GATE_SHARD="$1"
        source "$REPO_ROOT/test/repro/regression_programs.sh"
        regression_sweep "$REPO_ROOT"/test/fixtures/emit_reports/programs/*.elisa >/dev/null
        printf '%s\n' "${SWEEP_PROGRAMS[@]}"
    )
}
# The whole sweep, read from REGRESSION_PROGRAMS itself rather than through regression_sweep.
(
    source "$REPO_ROOT/test/repro/regression_programs.sh"
    printf '%s\n' "${REGRESSION_PROGRAMS[@]}" "$REPO_ROOT"/test/fixtures/emit_reports/programs/*.elisa
) | LC_ALL=C sort > "$WORK/whole"
declared_counts="$(grep -rhoE '^# gate-shards: [0-9]+' "$REPO_ROOT/test/parity" | awk '{print $3}' | sort -u)"
[ -n "$declared_counts" ] || fail "no sweep declares # gate-shards"
for count in $declared_counts $(for declared in $declared_counts; do echo $((declared * 4)); done); do
    : > "$WORK/union"
    for ((shard = 1; shard <= count; shard++)); do
        sweep_list "$shard/$count" >> "$WORK/union" || fail "shard $shard/$count did not run"
    done
    if ! LC_ALL=C sort "$WORK/union" | cmp -s - "$WORK/whole"; then
        fail "the $count shards of regression_sweep are not exactly the whole sweep"
    fi
done
( export ELISA_GATE_SHARD=0/8; source "$REPO_ROOT/test/repro/regression_programs.sh"; regression_sweep ) \
    >/dev/null 2>&1 && fail "regression_sweep accepted shard 0/8"

# gate_shard.sh: seven items, one with a space in it, over three and over nine shards.
source "$REPO_ROOT/test/parity/shared/gate_runner/gate_shard.sh"
printf 'item %s\n' 1 2 3 4 5 6 7 > "$WORK/items"
for count in 3 9; do
    : > "$WORK/line_union"; : > "$WORK/path_union"
    for ((shard = 1; shard <= count; shard++)); do
        ELISA_GATE_SHARD="$shard/$count" gate_shard_lines < "$WORK/items" >> "$WORK/line_union"
        tr '\n' '\0' < "$WORK/items" | ELISA_GATE_SHARD="$shard/$count" gate_shard_paths | tr '\0' '\n' >> "$WORK/path_union"
    done
    sort "$WORK/line_union" | cmp -s - "$WORK/items" || fail "the $count line shards are not exactly the 7 items"
    sort "$WORK/path_union" | cmp -s - "$WORK/items" || fail "the $count path shards are not exactly the 7 items"
done
( ELISA_GATE_SHARD=9/9 gate_shard_nothing_to_do "probe" 7 ) | grep -q 'nothing to check' \
    || fail "an empty shard did not say it had nothing to check"
( ELISA_GATE_SHARD=9/9 gate_shard_nothing_to_do "probe" 7 ) >/dev/null || fail "an empty shard did not pass"

# 2. The fuzz shards hold every mutant of the whole corpus once, with the same label and bytes.
# A check that succeeds with SKIP in its last line has a result of its own; SKIP further up
# tells of a case left out and does not make the check a skipped one.
expect_result() { # WANTED TEXT
    printf 'cat <<"TEXT"\n%s\nTEXT\n' "$2" > "$WORK/result_case.sh"
    mkdir -p "$WORK/results"
    ELISA_GATE_NO_CACHE=1 ELISA_GATE_LOG_DIR= bash "$REPO_ROOT/test/parity/run_all.sh" --exec-one "$WORK/results" result_case "$WORK/result_case.sh" > /dev/null
    [ "$(head -1 "$WORK/results/result_case.result" | cut -f1)" = "$1" ] || fail "a check that prints '$2' is not recorded as $1"
}
expect_result SKIP 'module smoke SKIP (no Python)'
expect_result ok $'SKIP one case\nmodule smoke OK'
expect_result ok 'module smoke OK'
fuzz_list() {
    ELISA_GATE_SHARD="$1" REPO_ROOT="$REPO_ROOT" python3 - "$REPO_ROOT/test/breadth" <<'PYTHON'
import hashlib, sys
sys.path.insert(0, sys.argv[1])
import malformed_input_fuzz as fuzz
def record(case):
    index, name, data, _ = case
    # The fuzz checks on several threads: one write for the whole line keeps lines apart.
    sys.stdout.write(f"{index} {name} {hashlib.sha256(data).hexdigest()}\n")
    sys.stdout.flush()
    return False
fuzz.check_case = record
sys.exit(fuzz.main())
PYTHON
}
fuzz_list 1/1 > "$WORK/fuzz_run"
grep -v '^malformed input:' "$WORK/fuzz_run" | LC_ALL=C sort > "$WORK/fuzz_whole"
# The corpus size the fuzz reports, against which the shards' indexes are counted.
corpus_size="$(sed -n -E 's/^malformed input: ([0-9]+) programs.*/\1/p' "$WORK/fuzz_run")"
[ -n "$corpus_size" ] && [ "$corpus_size" -gt 0 ] || fail "the malformed-input fuzz reported no corpus"
: > "$WORK/fuzz_union"
for ((shard = 1; shard <= 8; shard++)); do
    fuzz_list "$shard/8" | grep -v '^malformed input:' >> "$WORK/fuzz_union"
done
awk '{print $1}' "$WORK/fuzz_union" | sort -n | cmp -s - <(seq 0 $((corpus_size - 1))) \
    || fail "the 8 shards of the malformed-input fuzz do not hold each of its $corpus_size programs once"
LC_ALL=C sort "$WORK/fuzz_union" | cmp -s - "$WORK/fuzz_whole" \
    || fail "the 8 shards of the malformed-input fuzz differ from the unsharded corpus"

# 3. The dispatcher starts the longest jobs first.
fake_root="$WORK/root"
mkdir -p "$fake_root/test/parity/shared/gate_runner" "$fake_root/build"
cat > "$fake_root/test/parity/run_all.sh" <<'EOF'
# Stand-in for --exec-one: record the check's name in the order the checks start.
printf '%s\n' "$3" >> "$ORDER_FILE"
EOF
printf 'long\t500\nshort\t5\nsweep\t800\nmiddle\t300\n' > "$fake_root/build/gate-timings.tsv"
result_dir="$WORK/results"
mkdir -p "$result_dir"
: > "$result_dir/cmdlist"
for name in short unmeasured "sweep [2/4]" middle long; do
    printf '%s\0%s\0%s\0\0' "$result_dir" "$name" /bin/true >> "$result_dir/cmdlist"
done
ORDER_FILE="$WORK/order" ELISA_GATE_DISPATCH_LIBRARY_PATH_SET="" ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE="" \
    ELISA_GATE_DISPATCH_SDKROOT_SET="" ELISA_GATE_DISPATCH_SDKROOT_VALUE="" \
    python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_dispatch.py" "$result_dir" "$fake_root" 1 \
    || fail "gate_dispatch.py exited non-zero"
expected=$'long\nmiddle\nsweep [2/4]\nunmeasured\nshort'
[ "$(cat "$WORK/order" 2>/dev/null)" == "$expected" ] \
    || fail "dispatch order was: $(tr '\n' ',' < "$WORK/order" 2>/dev/null)"

# 4. The dispatcher keeps the checks within their memory. With 10 GB allowed and three
#    workers: `huge` (20 GB) starts because nothing else runs; while it runs nothing fits.
#    Then `big1` (8 GB) runs. `big2` (8 GB) does not fit beside it and waits for big1 to end;
#    `small` (1 GB) fits in the 2 GB spare beside big1 and still leaves big2 its 8 GB when
#    big1 ends, so it starts at once.
memory_root="$WORK/memory_root"
mkdir -p "$memory_root/test/parity" "$memory_root/build"
cat > "$memory_root/test/parity/run_all.sh" <<'EOF'
# Stand-in for --exec-one: record when the check starts and ends.
printf 'start %s\n' "$3" >> "$ORDER_FILE"
sleep 1
printf 'end %s\n' "$3" >> "$ORDER_FILE"
EOF
printf 'huge\t1000\nbig1\t900\nbig2\t800\nsmall\t10\n' > "$memory_root/build/gate-timings.tsv"
printf 'huge\t20971520\t1\nbig1\t8388608\t1\nbig2\t8388608\t1\nsmall\t1048576\t1\n' > "$memory_root/build/gate-memory.tsv"
memory_results="$WORK/memory_results"
mkdir -p "$memory_results"
: > "$memory_results/cmdlist"
for name in small big2 big1 huge; do
    printf '%s\0%s\0%s\0\0' "$memory_results" "$name" /bin/true >> "$memory_results/cmdlist"
done
printf 'MemTotal:       104857600 kB\nMemAvailable:   94371840 kB\n' > "$WORK/meminfo_plenty"
env -u ELISA_JOBS ORDER_FILE="$WORK/memory_order" ELISA_GATE_MEMINFO="$WORK/meminfo_plenty" \
    ELISA_GATE_DISPATCH_LIBRARY_PATH_SET="" ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE="" \
    ELISA_GATE_DISPATCH_SDKROOT_SET="" ELISA_GATE_DISPATCH_SDKROOT_VALUE="" \
    python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_dispatch.py" "$memory_results" "$memory_root" 3 10485760 > /dev/null \
    || fail "gate_dispatch.py with a memory budget exited non-zero"
# Line numbers of each event; big1 and small start in the same pass, in either order.
event_line() { grep -n -x "$1" "$WORK/memory_order" 2>/dev/null | head -1 | cut -d: -f1; }
memory_order_ok=1
[ "$(head -2 "$WORK/memory_order" 2>/dev/null)" == $'start huge\nend huge' ] || memory_order_ok=0
for event in "start big1" "start small" "end big1" "start big2"; do [ -n "$(event_line "$event")" ] || memory_order_ok=0; done
if [ "$memory_order_ok" -eq 1 ]; then
    (( $(event_line "start small") < $(event_line "end big1") )) || memory_order_ok=0
    (( $(event_line "start big2") > $(event_line "end big1") )) || memory_order_ok=0
fi
[ "$memory_order_ok" -eq 1 ] \
    || fail "memory admission order was: $(tr '\n' ',' < "$WORK/memory_order" 2>/dev/null)"

# 5. When the host's available memory runs low, the dispatcher stops the job started last and
#    runs it again later, and every check still runs to its end. A fake /proc/meminfo keeps
#    the memory low throughout, so each job is stopped up to its limit and then left to finish.
low_results="$WORK/low_results"
mkdir -p "$low_results"
: > "$low_results/cmdlist"
for name in first second; do
    printf '%s\0%s\0%s\0\0' "$low_results" "$name" /bin/true >> "$low_results/cmdlist"
done
printf 'first\t100\nsecond\t50\n' > "$memory_root/build/gate-timings.tsv"
: > "$memory_root/build/gate-memory.tsv"
printf 'MemTotal:       104857600 kB\nMemAvailable:   1048576 kB\n' > "$WORK/meminfo_low"
env -u ELISA_JOBS ORDER_FILE="$WORK/low_order" ELISA_GATE_MEMINFO="$WORK/meminfo_low" \
    ELISA_GATE_DISPATCH_LIBRARY_PATH_SET="" ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE="" \
    ELISA_GATE_DISPATCH_SDKROOT_SET="" ELISA_GATE_DISPATCH_SDKROOT_VALUE="" \
    python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_dispatch.py" "$low_results" "$memory_root" 2 > /dev/null 2> "$WORK/low_stderr" \
    || fail "gate_dispatch.py under low memory exited non-zero: $(cat "$WORK/low_stderr")"
grep -q "stopped 'second'" "$WORK/low_stderr" \
    || fail "the dispatcher did not stop the job started last under low memory: $(cat "$WORK/low_stderr")"
grep -qx "end first" "$WORK/low_order" && grep -qx "end second" "$WORK/low_order" \
    || fail "a check stopped under low memory never ran to its end: $(tr '\n' ',' < "$WORK/low_order" 2>/dev/null)"

# 6. push_sweep, taken from run_all.sh with the table of sweeps it reads once, names the shards
#    a sweep runs as.
sed -n '/^SWEEP_SCRIPTS=() /,/^}/p' "$REPO_ROOT/test/parity/run_all.sh" > "$WORK/push_sweep.sh"
printf '# gate-shards: 2\n' > "$WORK/wide_sweep.sh"
printf '# gate-shards: 2, at most 3 — a sweep of three items\n' > "$WORK/capped_sweep.sh"
shard_names() { # <shard scale> <sweep script> [pool workers]
    (
        push() { printf '%s\n' "$1"; }
        shard_scale="$1" GATE_JOBS="${3:-1}"
        source "$WORK/push_sweep.sh"
        push_sweep sweep "$2"
    )
}
[ "$(shard_names 9 "$WORK/wide_sweep.sh" | tail -1)" = "sweep [18/18]" ] \
    || fail "a wide pool did not multiply a declared split: $(shard_names 9 "$WORK/wide_sweep.sh" | tail -1)"
[ "$(shard_names 9 "$WORK/capped_sweep.sh" | tail -1)" = "sweep [3/3]" ] \
    || fail "a wide pool split a sweep past its cap: $(shard_names 9 "$WORK/capped_sweep.sh" | tail -1)"
[ "$(shard_names 1 "$WORK/capped_sweep.sh" | tail -1)" = "sweep [2/2]" ] \
    || fail "a capped sweep lost its declared split: $(shard_names 1 "$WORK/capped_sweep.sh" | tail -1)"
# A sweep in the repository is found in the table: it splits as its own declaration says.
real_sweep="$(grep -r -l -m1 --include='*.sh' -E '^# gate-shards: [0-9]+ ' "$REPO_ROOT/test" | head -1)"
real_count="$(sed -n -E 's/^# gate-shards: ([0-9]+) .*/\1/p' "$real_sweep" | head -1)"
[ "$(shard_names 1 "$real_sweep" | tail -1)" = "sweep [$real_count/$real_count]" ] \
    || fail "the sweep $real_sweep did not split $real_count ways: $(shard_names 1 "$real_sweep" | tail -1)"
# A sampled run pushes one shard of a sweep, picked by the sample number.
[ "$(ELISA_GATE_SWEEP_SAMPLE=20 shard_names 9 "$WORK/wide_sweep.sh" | tr '\n' ',')" = "sweep [3/18]," ] \
    || fail "a sampled sweep did not run its one shard: $(ELISA_GATE_SWEEP_SAMPLE=20 shard_names 9 "$WORK/wide_sweep.sh" | tr '\n' ',')"
# On a pool of three, shard 1 of 2 runs as shards 1, 3 and 5 of 6, which hold the same items;
# a sweep capped at three items cannot split further.
[ "$(ELISA_GATE_SWEEP_SAMPLE=20 shard_names 1 "$WORK/wide_sweep.sh" 3 | tr '\n' ',')" = "sweep [1/6],sweep [3/6],sweep [5/6]," ] \
    || fail "a sampled shard was not split over the pool: $(ELISA_GATE_SWEEP_SAMPLE=20 shard_names 1 "$WORK/wide_sweep.sh" 3 | tr '\n' ',')"
[ "$(ELISA_GATE_SWEEP_SAMPLE=20 shard_names 1 "$WORK/capped_sweep.sh" 3 | tr '\n' ',')" = "sweep [1/2]," ] \
    || fail "a sampled shard was split past its sweep's cap: $(ELISA_GATE_SWEEP_SAMPLE=20 shard_names 1 "$WORK/capped_sweep.sh" 3 | tr '\n' ',')"

# 7. The reporter's build. `user` is the longest check, so it would start first, but it uses the
#    reporter. On two workers, `free` and `free2` run one at a time beside the build, whose
#    status appears only once both have ended; then `user` runs.
reporter_results="$WORK/reporter_results"
mkdir -p "$reporter_results"
printf '#!/usr/bin/env bash\n# gate-reporter: none\n' > "$WORK/reporter_free.sh"
printf '#!/usr/bin/env bash\n' > "$WORK/reporter_user.sh"
reporter_cmdlist() {
    : > "$reporter_results/cmdlist"
    printf '%s\0%s\0%s\0\0' "$reporter_results" user "$WORK/reporter_user.sh" >> "$reporter_results/cmdlist"
    printf '%s\0%s\0%s\0\0' "$reporter_results" free "$WORK/reporter_free.sh" >> "$reporter_results/cmdlist"
    printf '%s\0%s\0%s\0\0' "$reporter_results" free2 "$WORK/reporter_free.sh" >> "$reporter_results/cmdlist"
}
reporter_dispatch() { # <order file> <status file>
    env -u ELISA_JOBS ORDER_FILE="$1" ELISA_GATE_REPORTER_STATUS="$2" \
        ELISA_GATE_DISPATCH_LIBRARY_PATH_SET="" ELISA_GATE_DISPATCH_LIBRARY_PATH_VALUE="" \
        ELISA_GATE_DISPATCH_SDKROOT_SET="" ELISA_GATE_DISPATCH_SDKROOT_VALUE="" \
        python3 "$REPO_ROOT/test/parity/shared/gate_runner/gate_dispatch.py" "$reporter_results" "$memory_root" 2 > /dev/null 2>&1
}
printf 'user\t100\nfree\t10\nfree2\t5\n' > "$memory_root/build/gate-timings.tsv"
reporter_cmdlist
(
    until grep -qx "end free2" "$WORK/reporter_order" 2>/dev/null; do sleep 0.1; done
    echo 0 > "$WORK/reporter_status"
) &
reporter_dispatch "$WORK/reporter_order" "$WORK/reporter_status" || fail "gate_dispatch.py beside the reporter's build exited non-zero"
wait
[ "$(tr '\n' ',' < "$WORK/reporter_order" 2>/dev/null)" = "start free,end free,start free2,end free2,start user,end user," ] \
    || fail "beside the reporter's build, checks did not run one worker short, or one that uses it did not wait: $(tr '\n' ',' < "$WORK/reporter_order" 2>/dev/null)"
echo 1 > "$WORK/reporter_failed"
reporter_cmdlist
reporter_dispatch "$WORK/reporter_failed_order" "$WORK/reporter_failed"
reporter_exit=$?
[ "$reporter_exit" -eq 2 ] && [ "$(grep -c '^start free' "$WORK/reporter_failed_order" 2>/dev/null)" = 2 ] \
    && ! grep -q "user" "$WORK/reporter_failed_order" 2>/dev/null \
    || fail "after the reporter failed: exit $reporter_exit, ran $(tr '\n' ',' < "$WORK/reporter_failed_order" 2>/dev/null)"

if [ "$failed" -ne 0 ]; then
    echo "gate_shards FAILED: $failed problems"
    exit 1
fi
echo "gate_shards OK: shards partition every sweep, and the longest checks start first within the memory allowed and once their reporter is built"
