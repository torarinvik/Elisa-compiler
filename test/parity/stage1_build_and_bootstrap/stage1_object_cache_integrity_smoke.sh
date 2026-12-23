#!/usr/bin/env bash
# Corrupt/legacy object-cache entries must miss without corrupting compiler outputs.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
source "$ROOT/test/parity/shared/object_cache.sh"
source "$ROOT/scripts/platform.sh"
BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$BIN"
allow_object_cache
python3 "$ROOT/scripts/stage1_object_cache/test_stage1_object_cache.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-object-cache-integrity.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
printf 'def main() -> i64:\n    return 42\n' > "$WORK/fixture.elisa"
export ELISA_STAGE1_BIN="$BIN" ELISA_STAGE1_CACHE=1 ELISA_STAGE1_CACHE_DIR="$WORK/cache"
bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/cold.o" "$WORK/fixture.elisa"
bash -x "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/hit.o" "$WORK/fixture.elisa" 2>"$WORK/hit.trace"
# Equal objects alone do not prove reuse: an ordinary recompile can match too.
# Trace the real wrapper and require admission to skip its compilation function.
if grep -Eq '^\++ run_stage1_driver_guarded$' "$WORK/hit.trace"; then
  echo 'warm cache request unexpectedly invoked compilation' >&2
  exit 1
fi
grep -Eq '^\++ exit 0$' "$WORK/hit.trace"
cmp "$WORK/cold.o" "$WORK/hit.o"
entries=("$WORK/cache/"*.o)
[[ ${#entries[@]} == 1 && -s "${entries[0]}" && -s "${entries[0]}.json" ]] || failed_here
printf 'corrupted cache fixture\n' > "${entries[0]}"
bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/recovered.o" "$WORK/fixture.elisa"
cmp "$WORK/cold.o" "$WORK/recovered.o"
# Old entries had no manifest; even plausible bytes alone must not authorize a hit.
rm "${entries[0]}.json"
printf 'legacy corrupt fixture\n' > "${entries[0]}"
bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/legacy-recovered.o" "$WORK/fixture.elisa"
cmp "$WORK/cold.o" "$WORK/legacy-recovered.o"
# Contract policy is part of object identity even when this small fixture has
# no contract sites and therefore happens to emit the same machine code.
export ELISA_STAGE1_CACHE_DIR="$WORK/contract-cache"
env -u ELISACORE_FORCE_CONTRACTS bash "$ROOT/scripts/elisac_stage1.sh" -O2 -o "$WORK/contracts-default.o" "$WORK/fixture.elisa"
ELISACORE_FORCE_CONTRACTS=1 bash "$ROOT/scripts/elisac_stage1.sh" -O2 -o "$WORK/contracts-forced.o" "$WORK/fixture.elisa"
contract_entries=("$WORK/contract-cache/"*.o)
[[ ${#contract_entries[@]} == 2 ]] || failed_here
# A transitive body edit must miss while the entry source and options stay fixed.
export ELISA_STAGE1_CACHE_DIR="$WORK/dependency-cache"
printf 'def leaf() -> i64:\n    return 42\n' > "$WORK/dependency.elisa"
printf 'include "dependency.elisa"\ndef main() -> i64:\n    return leaf()\n' > "$WORK/dependent.elisa"
bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/dependency-before.o" "$WORK/dependent.elisa"
printf 'def leaf() -> i64:\n    return 43\n' > "$WORK/dependency.elisa"
bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/dependency-after.o" "$WORK/dependent.elisa"
if cmp -s "$WORK/dependency-before.o" "$WORK/dependency-after.o"; then
  echo 'edited dependency incorrectly reused the old object' >&2
  exit 1
fi
dependency_entries=("$WORK/dependency-cache/"*.o)
[[ ${#dependency_entries[@]} == 2 ]] || failed_here
# Profile contents are an auxiliary input, even when the path stays unchanged.
export ELISA_STAGE1_CACHE_DIR="$WORK/profile-cache"
printf 'ELISA_PGO_V1\n' > "$WORK/optimization.profile"
bash "$ROOT/scripts/elisac_stage1.sh" -O2 -fprofile-use "$WORK/optimization.profile" -o "$WORK/profile-before.o" "$WORK/fixture.elisa"
printf 'ELISA_PGO_V1\nhot main\n' > "$WORK/optimization.profile"
bash "$ROOT/scripts/elisac_stage1.sh" -O2 -fprofile-use "$WORK/optimization.profile" -o "$WORK/profile-after.o" "$WORK/fixture.elisa"
profile_entries=("$WORK/profile-cache/"*.o)
[[ ${#profile_entries[@]} == 2 ]] || failed_here
printf 'invalid profile\n' > "$WORK/optimization.profile"
if bash "$ROOT/scripts/elisac_stage1.sh" -O2 -fprofile-use "$WORK/optimization.profile" -o "$WORK/profile-invalid.o" "$WORK/fixture.elisa" >"$WORK/profile.stdout" 2>"$WORK/profile.stderr"; then
  echo 'invalid edited profile incorrectly reused a cached object' >&2
  exit 1
fi
# Warnings are part of a successful compile's observable result.
export ELISA_STAGE1_CACHE_DIR="$WORK/warning-cache"
warning_fixture="$WORK/warning.elisa"
printf 'def main() -> i64:\n    tmp: i64 = 1\n    result: i64 = tmp + 1\n    later: i64 = 3\n    return result + later\n' > "$warning_fixture"
bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -o "$WORK/warning-cold.o" "$warning_fixture" >"$WORK/cold.stdout" 2>"$WORK/cold.stderr"
bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -o "$WORK/warning-hit.o" "$warning_fixture" >"$WORK/hit.stdout" 2>"$WORK/hit.stderr"
[[ -s "$WORK/cold.stderr" ]] || failed_here
cmp "$WORK/cold.stdout" "$WORK/hit.stdout"
cmp "$WORK/cold.stderr" "$WORK/hit.stderr"
cmp "$WORK/warning-cold.o" "$WORK/warning-hit.o"
warning_entries=("$WORK/warning-cache/"*.o)
[[ ${#warning_entries[@]} == 1 ]] || failed_here
printf 'damaged warning stream\n' > "${warning_entries[0]}.stderr"
bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -o "$WORK/warning-recovered.o" "$warning_fixture" >"$WORK/recovered.stdout" 2>"$WORK/recovered.stderr"
cmp "$WORK/cold.stdout" "$WORK/recovered.stdout"
cmp "$WORK/cold.stderr" "$WORK/recovered.stderr"
cmp "$WORK/warning-cold.o" "$WORK/warning-recovered.o"
# Failed compiles must not publish a reusable entry. The index of the files that a source
# includes is no entry: the key is made from it before the compile.
export ELISA_STAGE1_CACHE_DIR="$WORK/failure-cache"
printf 'def main() -> i64:\n    return unknown_cache_fixture_name\n' > "$WORK/failure.elisa"
if bash "$ROOT/scripts/elisac_stage1.sh" -o "$WORK/failure.o" "$WORK/failure.elisa" >"$WORK/failure.stdout" 2>"$WORK/failure.stderr"; then
  echo 'invalid fixture unexpectedly compiled' >&2
  exit 1
fi
[[ ! -d "$WORK/failure-cache" ]] || [[ -z "$(find "$WORK/failure-cache" -path "$WORK/failure-cache/dependencies" -prune -o -type f -print)" ]] || failed_here
echo 'stage1_object_cache_integrity_smoke OK: objects and diagnostics match; damaged entries recompile; failures are not cached'
