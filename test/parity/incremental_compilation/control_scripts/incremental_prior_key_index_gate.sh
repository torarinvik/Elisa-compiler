#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# Each control uses the same explicitly selected, fresh candidate product.
for control in incremental_name_uniqueness_control incremental_prior_key_index_control incremental_anchor_control incremental_codec_integrity_control incremental_ga_reuse_control incremental_ga_cache_control incremental_shadow_gate_control incremental_semantic_session_control compile_session_module_state_smoke incremental_compile_session_control; do
    bash "$ROOT/test/parity/incremental_compilation/control_scripts/$control.sh"
done
bash "$ROOT/test/parity/incremental_compilation/control_scripts/incremental_semantic_graph_optout_control.sh"
