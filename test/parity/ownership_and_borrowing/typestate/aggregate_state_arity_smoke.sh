#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

arity=$(printf 'struct Pair[?, ?]:\n    value: i32\ndef bad(value: Pair[&]) -> Pair[&]:\n    return value\n' | "$RPT")
grep -q "expects 2 aggregate state arguments, got 1" <<< "$arity"

plain=$(printf 'struct Plain:\n    value: i32\ndef bad(value: Plain[&]) -> Plain[&]:\n    return value\n' | "$RPT")
grep -q "does not declare an aggregate state parameter" <<< "$plain"

valid=$(printf 'struct Holder[?, ?]:\n    value: i32\ndef read(value: Holder[&, !]) -> i32:\n    return value.value\n' | "$RPT")
grep -q '^D 0$' <<< "$valid"

generic=$(printf 'struct Box[T]:\n    value: T\ndef read(value: Box[i32]) -> i32:\n    return value.value\n' | "$RPT")
grep -q '^D 0$' <<< "$generic"

echo "aggregate state arity smoke OK" >&2
