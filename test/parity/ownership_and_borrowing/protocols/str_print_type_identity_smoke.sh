#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
bash "$ROOT/test/parity/ownership_and_borrowing/protocols/str_print_type_identity_control.sh"
