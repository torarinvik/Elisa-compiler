# shellcheck shell=bash
# For checks of the cache of objects in scripts/elisac_stage1.sh.

# The wrapper gives no cache to a run that lets a stale compiler pass, or that changes where the
# loader looks for libraries. A check of the cache would then test nothing, so it drops both.
allow_object_cache() {
  unset ELISA_ALLOW_STALE_STAGE1 "${!LD_@}" "${!DYLD_@}"
}
