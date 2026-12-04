#!/usr/bin/env bash
set -euo pipefail

# Runs every proof admission checker (check_*.py) in the topic folders below this one.
PROOF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER_COUNT=0

while IFS= read -r checker; do
    CHECKER_COUNT=$((CHECKER_COUNT + 1))
    printf '==> %s\n' "${checker#"$PROOF_DIR"/}"
    python3 "$checker"
done < <(find "$PROOF_DIR" -type f -name 'check_*.py' | sort)

if [[ "$CHECKER_COUNT" -eq 0 ]]; then
    printf 'no proof admission checkers found in %s\n' "$PROOF_DIR" >&2
    exit 2
fi

printf 'all %s proof admission checkers passed\n' "$CHECKER_COUNT"
