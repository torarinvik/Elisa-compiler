#!/usr/bin/env bash
# The partition object cache (ELISA_STAGE1_PART_CACHE_DIR, codegen_parallel_emit_cache.elisa).
# An object built from the cache must be byte for byte the object built without it:
#
# 1. A cold build stores every partition, and a warm build of the same source takes every
#    partition from the cache and writes the same object.
# 2. After an edit to one function's body, a warm build compiles only the partitions the edit
#    reaches, and writes the object that a build with an empty cache writes.
# 3. The program built from the cache behaves as the one emitted serially.
# 4. No partition holds more than 40,000 instructions (PART_CACHE_MAX_WEIGHT): the program's
#    functions call no helper of their own, so every partition can be cut that small.
# 5. A function that calls three heavy helpers of its own makes a chain of single callers over
#    40,000 instructions. The cached emission cuts it at the helpers, so no partition holds
#    more than 40,000 there either.
# 6. A type that is added in front of the others misses only the partition of its own functions: the
#    names of tuples and of the payloads of packed enums do not count the types before them.
# 7. Another optimisation level, or another LLVM option from the environment, takes nothing from
#    the cache.
#
# It also runs the unit tests of the rebuild's side of the cache (stage1_part_cache.py).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
python3 -B "$ROOT/scripts/stage1_build_support/test_stage1_part_cache.py"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
[[ -x "$STAGE1" ]] || { echo "partition object cache smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-partition-cache.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# write_program PATH CONSTANT: 256 private functions of straight-line work, enough for several
# partitions, calling across them. CONSTANT appears in the body of step_41 alone.
write_program() {
    local path="$1" constant="$2" f k
    {
        echo "module Wide:"
        echo "    private:"
        for f in $(seq 0 255); do
            echo "        def step_$f(x: i64, depth: i64) -> i64:"
            echo "            v: mutable i64 = x"
            for k in $(seq 1 100); do
                echo "            v <- (v * $(( k % 13 + 2 )) + $(( f + k ))) % 1000003"
            done
            [[ "$f" == 41 ]] && echo "            v <- (v + $constant) % 1000003"
            echo "            return v if depth == 0"
            echo "            step_$(( (f + 128) % 256 ))(v, depth - 1)"
            echo
        done
        echo "    public:"
        echo "        def run(x: i64) -> i64:"
        echo "            total: mutable i64 = x"
        for f in $(seq 0 255); do
            echo "            total <- total + step_$f(total % 97, 1)"
        done
        echo "            total"
        echo
        echo "def main() -> i64:"
        echo "    Wide::run(7) % 100"
    } > "$path"
}

# build CACHE OUTPUT SOURCE [EMIT [LEVEL]]: a partitioned, partition-optimised build, at -O1
# unless LEVEL says otherwise, with CACHE as the cache folder. OUTPUT.log keeps one `hit` or `miss` line per partition.
build() {
    local cache="$1" output="$2" source="$3" emit="${4:-obj}" level="${5:--O1}"
    ELISA_STAGE1_JOBS=3 ELISA_STAGE1_PARTITION_OPTIMIZE=1 ELISA_STAGE1_PART_CACHE_DIR="$cache" \
    ELISA_STAGE1_TIMINGS=1 "$STAGE1" -emit "$emit" "$level" -o "$output" "$source" >"$output.out" 2>&1 || {
        echo "partition object cache smoke: building $(basename "$output") failed" >&2
        cat "$output.out" >&2
        exit 1
    }
    grep -E '^stage1-part-cache: part [0-9]+ (hit|miss), [0-9]+ instructions(, [0-9]+ ms)?$' "$output.out" > "$output.log" || true
}

count() {
    grep -c " $1, " "$2" || true
}

# The source path is part of every partition's bitcode, so the edit is made in place.
write_program "$WORK/wide.elisa" 11

build "$WORK/cache" "$WORK/cold.o" "$WORK/wide.elisa"
parts="$(wc -l < "$WORK/cold.o.log" | tr -d ' ')"
(( parts >= 4 )) || {
    echo "partition object cache smoke: expected at least 4 cached partitions, got $parts" >&2
    cat "$WORK/cold.o.out" >&2
    exit 1
}
(( $(count miss "$WORK/cold.o.log") == parts )) || { echo "partition object cache smoke: a cold build hit" >&2; exit 1; }
heaviest="$(sed -E 's/.*, ([0-9]+) instructions.*/\1/' "$WORK/cold.o.log" | sort -n | tail -1)"
(( heaviest <= 40000 )) || {
    echo "partition object cache smoke: a partition holds $heaviest instructions, more than 40,000" >&2
    cat "$WORK/cold.o.log" >&2
    exit 1
}

build "$WORK/cache" "$WORK/warm.o" "$WORK/wide.elisa"
(( $(count hit "$WORK/warm.o.log") == parts )) || {
    echo "partition object cache smoke: a warm build of the same source missed:" >&2
    cat "$WORK/warm.o.log" >&2
    exit 1
}
cmp "$WORK/cold.o" "$WORK/warm.o" || { echo "partition object cache smoke: the warm object differs from the cold one" >&2; exit 1; }

ELISA_LLVM_OPTIONS="-unroll-threshold=151" build "$WORK/cache" "$WORK/option.o" "$WORK/wide.elisa"
(( $(count miss "$WORK/option.o.log") == parts )) || {
    echo "partition object cache smoke: a build with another LLVM option took objects made without it:" >&2
    cat "$WORK/option.o.log" >&2
    exit 1
}
build "$WORK/cache" "$WORK/level.o" "$WORK/wide.elisa" obj -O2
(( $(count hit "$WORK/level.o.log") == 0 && $(count miss "$WORK/level.o.log") >= 4 )) || {
    echo "partition object cache smoke: a build at -O2 took objects made at -O1:" >&2
    cat "$WORK/level.o.log" >&2
    exit 1
}

write_program "$WORK/wide.elisa" 12
build "$WORK/cache" "$WORK/edited-warm.o" "$WORK/wide.elisa"
misses="$(count miss "$WORK/edited-warm.o.log")"
(( misses >= 1 && misses <= 2 && $(count hit "$WORK/edited-warm.o.log") >= parts - 3 )) || {
    echo "partition object cache smoke: an edit to one function should miss one or two partitions:" >&2
    cat "$WORK/edited-warm.o.log" >&2
    exit 1
}
build "$WORK/empty-cache" "$WORK/edited-cold.o" "$WORK/wide.elisa"
cmp "$WORK/edited-warm.o" "$WORK/edited-cold.o" || {
    echo "partition object cache smoke: after an edit, the warm object differs from one built with an empty cache" >&2
    exit 1
}

build "$WORK/cache" "$WORK/edited" "$WORK/wide.elisa" exe
ELISA_STAGE1_JOBS=1 "$STAGE1" -emit exe -O1 -o "$WORK/serial" "$WORK/wide.elisa" >"$WORK/serial.out" 2>&1 || {
    echo "partition object cache smoke: the serial build failed" >&2
    cat "$WORK/serial.out" >&2
    exit 1
}
set +e
"$WORK/edited"; cached_status=$?
"$WORK/serial"; serial_status=$?
set -e
(( cached_status == serial_status )) || {
    echo "partition object cache smoke: the cached program exits $cached_status, the serial one $serial_status" >&2
    exit 1
}

# write_chain_program PATH: `run` calls three private helpers of about 14,000 instructions, each
# from one place, so with `main` they make one chain of single callers of over 40,000. The input
# comes from outside the program, so the compiler cannot evaluate `run` ahead of time.
write_chain_program() {
    local path="$1" helper k
    {
        echo "module Chain:"
        echo "    private:"
        for helper in 0 1 2; do
            echo "        def heavy_$helper(x: i64) -> i64:"
            echo "            v: mutable i64 = x"
            for k in $(seq 1 950); do
                echo "            v <- (v * $(( k % 13 + 2 )) + $(( helper + k ))) % 1000003"
            done
            echo "            v"
            echo
        done
        echo "    public:"
        echo "        def run(x: i64) -> i64:"
        echo "            heavy_0(x) + heavy_1(x + 1) + heavy_2(x + 2)"
        echo
        echo '@link_name("atoi")'
        echo "extern chain_input(text: cstr) -> i32"
        echo
        echo "def main() -> i64:"
        echo '    Chain::run(chain_input("5").i64()) % 100'
    } > "$path"
}
write_chain_program "$WORK/chain.elisa"
build "$WORK/chain-cache" "$WORK/chain.o" "$WORK/chain.elisa"
chain_parts="$(wc -l < "$WORK/chain.o.log" | tr -d ' ')"
heaviest_chain="$(sed -E 's/.*, ([0-9]+) instructions.*/\1/' "$WORK/chain.o.log" | sort -n | tail -1)"
(( chain_parts >= 2 && ${heaviest_chain:-0} <= 40000 )) || {
    echo "partition object cache smoke: a chain of single callers over 40,000 instructions was not cut" \
        "($chain_parts partitions, the heaviest ${heaviest_chain:-none})" >&2
    cat "$WORK/chain.o.out" >&2
    exit 1
}

# write_typed_program PATH ADDED: 64 functions of about 1,400 instructions that each read a packed
# enum's payload and give a tuple. ADDED=yes puts another enum and another tuple in front of them.
write_typed_program() {
    local path="$1" added="$2" f k
    {
        if [[ "$added" == yes ]]; then
            echo "module Added:"
            echo "    packed enum Mark:"
            echo "        Point(across: i64, up: f64)"
            echo
            echo "    def marked(x: i64) -> (place: f64, seen: bool):"
            echo "        (x.f64(), x > 1)"
            echo
        fi
        echo "module Typed:"
        echo "    packed enum Shape:"
        echo "        Box(width: i64, height: i64)"
        echo "        Bar(length: i64, depth: i64, weight: i64)"
        echo
        for f in $(seq 0 63); do
            echo "    def step_$f(shape: Shape, x: i64) -> (sum: i64, large: bool):"
            echo "        v: mutable i64 = match shape:"
            echo "            Shape.Box(width, height): width * height + x"
            echo "            Shape.Bar(length, depth, weight): length + depth * weight + x"
            for k in $(seq 1 90); do
                echo "        v <- (v * $(( k % 13 + 2 )) + $(( f + k ))) % 1000003"
            done
            echo "        (v, v > 9)"
            echo
        done
        # A second caller of each, so that they are no chain of single callers.
        echo "    def again(shape: Shape, x: i64) -> i64:"
        echo "        total: mutable i64 = x"
        for f in $(seq 0 63); do
            echo "        total <- total + step_$f(shape, total % 89).sum"
        done
        echo "        total"
        echo
        echo "def main() -> i64:"
        [[ "$added" == yes ]] && echo "    return 1 if not Added::marked(5).seen"
        echo "    total: mutable i64 = 0"
        echo "    region shapes(4096):"
        echo "        store: Typed::Shape.Store[Local] = Typed::Shape.Store(shapes)"
        echo "        in store:"
        echo "            box: Typed::Shape = new Typed::Shape.Box(width: 3, height: 4)"
        for f in $(seq 0 63); do
            echo "            total <- total + Typed::step_$f(box, total % 97).sum"
        done
        echo "            total <- total + Typed::again(box, total % 83)"
        echo "    total % 100"
    } > "$path"
}
write_typed_program "$WORK/typed.elisa" no
build "$WORK/typed-cache" "$WORK/typed.o" "$WORK/typed.elisa"
typed_parts="$(wc -l < "$WORK/typed.o.log" | tr -d ' ')"
write_typed_program "$WORK/typed.elisa" yes
build "$WORK/typed-cache" "$WORK/typed-added.o" "$WORK/typed.elisa"
typed_misses="$(count miss "$WORK/typed-added.o.log")"
(( typed_parts >= 4 && typed_misses <= 2 )) || {
    echo "partition object cache smoke: a new type missed $typed_misses of $typed_parts partitions:" >&2
    cat "$WORK/typed-added.o.out" >&2
    exit 1
}
echo "partition object cache smoke: ok ($parts partitions; an edit missed $misses, a new type $typed_misses of $typed_parts; the heaviest chain partition holds $heaviest_chain instructions)"
