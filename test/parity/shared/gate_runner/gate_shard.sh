# shellcheck shell=bash
# The share of a sweep that one gate shard checks. Sourced by every check that declares
# `# gate-shards: N` (see SHARDS in test/parity/run_all.sh).
#
# The gate runs such a check as several checks, `NAME [K/N]`, and run_shard.sh hands each its
# K/N in ELISA_GATE_SHARD. The sweep's items are dealt round-robin, the K-th of every N, so
# each shard gets a similar mix of slow and quick items whatever order the list is in. With
# ELISA_GATE_SHARD unset a check sweeps everything, as 1/1.
#
#   gate_shard_parse          sets GATE_SHARD_NUMBER and GATE_SHARD_COUNT; exits 2 on a
#                             malformed ELISA_GATE_SHARD
#   gate_shard_is_whole       succeeds when this run checks the whole sweep
#   gate_shard_lines          copies stdin to stdout, keeping this shard's lines
#   gate_shard_paths          the same for NUL-separated paths (find -print0)
#   gate_shard_nothing_to_do  ends a check whose shard holds no item as a pass

gate_shard_parse() {
    local shard="${ELISA_GATE_SHARD:-1/1}"
    if [[ ! "$shard" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] || (( BASH_REMATCH[1] > BASH_REMATCH[2] )); then
        echo "gate shard: ELISA_GATE_SHARD must be K/N with 1 <= K <= N, got '$shard'" >&2
        exit 2
    fi
    GATE_SHARD_NUMBER="${BASH_REMATCH[1]}"
    GATE_SHARD_COUNT="${BASH_REMATCH[2]}"
}

gate_shard_is_whole() {
    gate_shard_parse
    (( GATE_SHARD_COUNT == 1 ))
}

gate_shard_lines() {
    gate_shard_parse
    awk -v number="$GATE_SHARD_NUMBER" -v count="$GATE_SHARD_COUNT" '(NR - 1) % count == number - 1'
}

gate_shard_paths() {
    gate_shard_parse
    local path index=0
    while IFS= read -r -d '' path; do
        (( index % GATE_SHARD_COUNT == GATE_SHARD_NUMBER - 1 )) && printf '%s\0' "$path"
        index=$((index + 1))
    done
    return 0
}

# A wide pool splits a sweep into more shards than it may have items, so a shard can be
# empty. Call this when the WHOLE sweep is known to be non-empty but this shard got nothing:
# $1 names the check, $2 the size of the whole sweep.
gate_shard_nothing_to_do() {
    gate_shard_parse
    echo "$1: shard $GATE_SHARD_NUMBER/$GATE_SHARD_COUNT holds none of the $2 items; nothing to check"
    exit 0
}
