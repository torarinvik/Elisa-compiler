#!/usr/bin/env bash
# Single-source-of-truth guard for the VENDORED Elisa runtime.
#
# The stage1 frontend in this repo vendors Elisa-core's stdlib under
# elisacore_std/. Vendoring risks silent drift, so this
# script diffs the vendored copy against the canonical copy in Elisa-core and
# fails (exit 1) on any difference. Run it in CI and before any frontend work.
#
# Resolve Elisa-core via $ELISA_CORE, else assume the conventional sibling path.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
VENDORED="$REPO_ROOT/elisacore_std"

ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
CANONICAL="$ELISA_CORE/compiler/runtime/elisacore_std"

if [[ ! -d "$CANONICAL" ]]; then
	echo "error: canonical runtime not found at: $CANONICAL" >&2
	echo "       set \$ELISA_CORE to your Elisa-core checkout." >&2
	exit 2
fi

DRIFT_REPORT="$(mktemp "${TMPDIR:-/tmp}/elisa-runtime-drift.XXXXXX")"
trap 'rm -f "$DRIFT_REPORT"' EXIT

if diff -rq "$CANONICAL" "$VENDORED" >"$DRIFT_REPORT" 2>&1; then
	echo "runtime in sync: vendored == canonical ($(ls "$VENDORED"/*.elisa | wc -l | tr -d ' ') files)"
	exit 0
fi

echo "RUNTIME DRIFT DETECTED — vendored copy diverges from Elisa-core:" >&2
cat "$DRIFT_REPORT" >&2
echo >&2
# Copying the whole folder would undo what was changed here and not in Elisa-core. A copy that
# Elisa-core once had is only out of date and can be replaced; any other holds changes of its own.
behind=() ahead=()
while IFS= read -r file; do
	[[ -f "$VENDORED/$file" ]] && cmp -s "$CANONICAL/$file" "$VENDORED/$file" && continue
	if [[ ! -e "$VENDORED/$file" ]] ||
		git -C "$ELISA_CORE" cat-file -e "$(git hash-object --no-filters "$VENDORED/$file")" 2>/dev/null; then
		behind+=("$file")
	else
		ahead+=("$file")
	fi
done < <(cd "$CANONICAL" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)

if ((${#ahead[@]})); then
	echo "Do NOT copy these from Elisa-core; they have changes that it lacks, which belong there first:" >&2
	printf '  %s\n' "${ahead[@]}" >&2
fi
if ((${#behind[@]})); then
	echo "Out of date or missing here; re-vendor with:" >&2
	for file in "${behind[@]}"; do
		echo "  cp \"$CANONICAL/$file\" \"$VENDORED/$file\"" >&2
	done
fi
exit 1
