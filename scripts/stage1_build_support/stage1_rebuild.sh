#!/usr/bin/env bash
# `elisac_stage1.sh --rebuild`: build this checkout's product with an earlier stage1 product
# of the same checkout as the bootstrap compiler, instead of with Stage0.
#
# A Stage0 seed reruns the Go compiler's analysis of the whole compiler and peaks near
# 14 GB. A stage1 product analyses the same sources in a few minutes at about a third of
# that memory, and spreads object emission over ELISA_STAGE1_JOBS processes.
#
# The seed accepts a stage1 bootstrap only when it is fresh against its own sources, and
# a product checks that its recorded bootstrap still exists unchanged. Editing the
# checkout makes its product stale, so the bootstrap is a snapshot, taken by
# install_stage1.sh while the product was still fresh, under
# build/stage1-rebuild/<product SHA-256>/stage1. A rebuild takes a snapshot of the current
# product when it is fresh, builds with the newest snapshot, then snapshots the new
# product. It keeps the snapshot the product was built by and the product's own, and
# removes the others.
#
# The product records its bootstrap and optimisation level in its provenance. A wrapper
# run with ELISACORE_BIN naming another compiler compares the product against that
# compiler instead, and calls it stale; unset ELISACORE_BIN to use a rebuilt product.
#
#   ELISA_STAGE1_SEED_OPT_LEVEL   optimisation of the product (default -O2: as fast to rebuild as
#                                 -O1 once the partition cache is warm, and its product compiles
#                                 about 3% faster; -O3 makes each rebuild take minutes)
#   ELISA_STAGE1_JOBS             object emission processes (default ELISA_FAST_CORES: the fast
#                                 cores of an Apple processor, else half the cores)
#   ELISA_STAGE1_PARTITION_OPTIMIZE  1 (default) optimises each emission process's functions
#                                 there, a faster build of a slightly slower product; 0
#                                 optimises the whole module first, as a seed does
#   ELISA_STAGE1_PART_CACHE_DIR   where partitions' objects are kept between rebuilds
#                                 (default build/stage1-part-cache; empty turns the cache
#                                 off). See docs/compiler/partition_object_cache.md.
#   ELISA_STAGE1_PART_CACHE_MAX_MB  the cache's size after a rebuild prunes it (default 2048)
#   ELISA_STAGE1_REBUILD_FORCE    1 rebuilds even when the product is current
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$ROOT/scripts/platform.sh"
BIN="$ROOT/bin/elisac-stage1"
SNAPSHOTS="$ROOT/build/stage1-rebuild"
PYTHON="${ELISA_TOOL_PYTHON:-python3}"

# The SHA-256 of a file.
file_sha256() {
  elisa_sha256 "$1" | awk '{print $1}'
}

# Whether the product is fresh against this checkout's sources, its recorded bootstrap
# compared as recorded rather than against a caller's ELISACORE_BIN.
product_is_fresh() {
  [[ -x "$BIN" && -f "$BIN.provenance.json" ]] || return 1
  env -u ELISACORE_BIN -u ELISA_STAGE1_SEED_BOOTSTRAP_BIN -u ELISA_STAGE1_SEED_STAGE0_BIN \
    -u BOOTSTRAP_BIN -u STAGE0_BIN -u ELISA_STAGE1_SEED_OPT_LEVEL \
    -u ELISA_STAGE1_SEED_RUNTIME_OBJ -u ELISA_STAGE1_SEED_RUNTIME_SHA256 \
    "$PYTHON" "$ROOT/scripts/stage1_provenance.py" check "$ROOT" "$BIN" 2>/dev/null
}

# Snapshots the fresh product under its SHA-256, unless that snapshot exists.
snapshot_product() {
  local digest
  digest="$(file_sha256 "$BIN")"
  [[ -x "$SNAPSHOTS/$digest/stage1/bin/elisac-stage1" ]] && return 0
  mkdir -p "$SNAPSHOTS"
  ELISAC_PREFIX="$SNAPSHOTS/$digest" bash "$ROOT/scripts/install_stage1.sh" >/dev/null
  echo "rebuild: snapshot of the product at $SNAPSHOTS/$digest/stage1" >&2
}

# The newest snapshot's product.
newest_snapshot() {
  local newest=""
  local candidate
  for candidate in "$SNAPSHOTS"/*/stage1/bin/elisac-stage1; do
    [[ -x "$candidate" ]] || continue
    if [[ -z "$newest" || "$candidate" -nt "$newest" ]]; then
      newest="$candidate"
    fi
  done
  printf '%s' "$newest"
}

# Removes the snapshots that neither the product nor the snapshot of it needs.
prune_snapshots() {
  local keep_product keep_bootstrap directory
  keep_product="$(file_sha256 "$BIN")"
  keep_bootstrap="$("$PYTHON" -c 'import json, sys
print(json.load(open(sys.argv[1]))["seed_configuration"]["bootstrap_compiler"]["path"])' "$BIN.provenance.json")"
  for directory in "$SNAPSHOTS"/*/; do
    directory="${directory%/}"
    [[ "$(basename "$directory")" == "$keep_product" ]] && continue
    # The provenance records the bootstrap's physical path; a checkout reached through a
    # symbolic link names the same snapshot by another path.
    [[ "$keep_bootstrap" == "$directory/"* || "$keep_bootstrap" == "$(cd -- "$directory" && pwd -P)/"* ]] && continue
    rm -rf -- "$directory"
  done
}

# Whether the fresh product is already what this rebuild would make: built by a stage1
# snapshot at the requested optimisation and partition mode. Editing nothing since the last
# rebuild then costs a provenance check instead of a whole self-compile.
product_is_rebuilt() {
  "$PYTHON" - "$BIN.provenance.json" "${ELISA_STAGE1_SEED_OPT_LEVEL:--O2}" "${ELISA_STAGE1_PARTITION_OPTIMIZE:-1}" <<'PY'
import json, sys
seed = json.load(open(sys.argv[1]))["seed_configuration"]
wanted_partition = sys.argv[3] == "1"
sys.exit(0 if seed.get("bootstrap_kind") == "stage1"
         and seed.get("optimization_level") == sys.argv[2]
         and seed.get("partition_optimize") == wanted_partition else 1)
PY
}

# A checkout without a product (a new worktree) adopts the product of another worktree of the
# same repository when it is fresh against this checkout's sources: the provenance check
# compares their content, so a worktree made from a seeded branch needs no seed of its own.
# The copy is newer than every source, as a product built here would be. It is snapshotted
# while it is fresh, so the rebuild after the first edit has a bootstrap to build with.
adopt_sibling_product() {
  local worktree candidate runtime_object
  while IFS= read -r worktree; do
    [[ "$worktree" == "$ROOT" ]] && continue
    candidate="$worktree/bin/elisac-stage1"
    runtime_object="$worktree/build/runtime/elisacore_runtime.o"
    [[ -x "$candidate" && -f "$candidate.provenance.json" && -f "$runtime_object" && -s "$runtime_object.inputs.sha256" ]] || continue
    mkdir -p "$ROOT/bin" "$ROOT/build/runtime"
    cp "$candidate.provenance.json" "$BIN.provenance.json"
    cp "$runtime_object" "$ROOT/build/runtime/elisacore_runtime.o"
    # The runtime's freshness stamp (hashes of its inputs) travels with it.
    cp "$runtime_object.inputs.sha256" "$ROOT/build/runtime/elisacore_runtime.o.inputs.sha256"
    cp "$candidate" "$BIN"
    if product_is_fresh; then
      echo "rebuild: adopted the current product of $worktree" >&2
      return 0
    fi
    rm -f -- "$BIN" "$BIN.provenance.json" "$ROOT/build/runtime/elisacore_runtime.o" "$ROOT/build/runtime/elisacore_runtime.o.inputs.sha256"
  done < <(git -C "$ROOT" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  return 1
}

# Otherwise a sibling's product that is fresh in its own worktree can still be the bootstrap:
# its own installer snapshots it here, which a rebuild then compiles this checkout with.
snapshot_sibling_product() {
  local worktree candidate digest
  while IFS= read -r worktree; do
    [[ "$worktree" == "$ROOT" ]] && continue
    candidate="$worktree/bin/elisac-stage1"
    [[ -x "$candidate" && -f "$candidate.provenance.json" ]] || continue
    digest="$(file_sha256 "$candidate")"
    mkdir -p "$SNAPSHOTS"
    if ELISAC_PREFIX="$SNAPSHOTS/$digest" bash "$worktree/scripts/install_stage1.sh" >/dev/null 2>&1; then
      echo "rebuild: building with a snapshot of $worktree's product" >&2
      return 0
    fi
    rm -rf -- "${SNAPSHOTS:?}/$digest"
  done < <(git -C "$ROOT" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  return 1
}

# A checkout with no snapshot takes its bootstrap from a sibling worktree: it adopts a
# product that is fresh here, or else snapshots one that is fresh in its own worktree. A
# product adopted before adoption snapshotted it, and since made stale by an edit, takes
# the second way too.
if [[ -z "$(newest_snapshot)" ]]; then
  if [[ ! -e "$BIN" ]] && adopt_sibling_product; then
    snapshot_product
    exit 0
  fi
  product_is_fresh || snapshot_sibling_product || true
fi

if product_is_fresh; then
  if [[ "${ELISA_STAGE1_REBUILD_FORCE:-0}" != 1 ]] && product_is_rebuilt; then
    echo "rebuild: the product is current; nothing to rebuild (ELISA_STAGE1_REBUILD_FORCE=1 rebuilds anyway)" >&2
    exit 0
  fi
  snapshot_product
fi
bootstrap="$(newest_snapshot)"
if [[ -z "$bootstrap" ]]; then
  echo "rebuild: no stage1 snapshot to build with; seed once with Stage0 (scripts/elisac_stage1.sh --seed)" >&2
  exit 2
fi
snapshot_root="$(cd -- "$(dirname -- "$bootstrap")/.." && pwd)"
runtime="$snapshot_root/build/runtime/elisacore_runtime.o"
echo "rebuild: building with $bootstrap" >&2
part_cache="${ELISA_STAGE1_PART_CACHE_DIR-$ROOT/build/stage1-part-cache}"
part_cache_recipe=""
if [[ -n "$part_cache" ]]; then
  mkdir -p "$part_cache"
  part_cache_recipe="$("$PYTHON" "$ROOT/scripts/stage1_build_support/stage1_part_cache.py" recipe "$snapshot_root")"
fi
status=0
ELISA_STAGE1_PART_CACHE_DIR="$part_cache" \
ELISA_STAGE1_PART_CACHE_RECIPE="$part_cache_recipe" \
ELISACORE_BIN="$bootstrap" \
ELISA_STAGE1_SEED_BOOTSTRAP_KIND=stage1 \
ELISA_STAGE1_SEED_RUNTIME_OBJ="$runtime" \
ELISA_STAGE1_SEED_RUNTIME_SHA256="$(file_sha256 "$runtime")" \
ELISA_STAGE1_SEED_OPT_LEVEL="${ELISA_STAGE1_SEED_OPT_LEVEL:--O2}" \
ELISA_STAGE1_JOBS="${ELISA_STAGE1_JOBS:-$ELISA_FAST_CORES}" \
ELISA_STAGE1_PARTITION_OPTIMIZE="${ELISA_STAGE1_PARTITION_OPTIMIZE:-1}" \
  bash "$ROOT/scripts/elisac_stage1.sh" --seed || status=$?
(( status == 0 )) || exit "$status"
snapshot_product
prune_snapshots
[[ -z "$part_cache" ]] || "$PYTHON" "$ROOT/scripts/stage1_build_support/stage1_part_cache.py" prune "$part_cache" "${ELISA_STAGE1_PART_CACHE_MAX_MB:-2048}"
