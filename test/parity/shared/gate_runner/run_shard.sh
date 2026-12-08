#!/usr/bin/env bash
# run_shard.sh K/N SCRIPT: run one shard of a sweep check (see SHARDS in test/parity/run_all.sh).
# The sweep reads ELISA_GATE_SHARD and checks only its K-th share of the programs.
set -euo pipefail
export ELISA_GATE_SHARD="$1"
shift
exec bash "$@"
