#!/usr/bin/env bash
set -euo pipefail
# Keep the existing control in the full parity gate discovery.
# gate-shards: 2, at most 2 — the control builds at two optimisation levels; the gate runs each
# level as a check of its own (incremental_ga_reuse_control.sh picks its level).
exec bash "$(dirname -- "${BASH_SOURCE[0]}")/incremental_ga_reuse_control.sh" "$@"
