#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
python3 "$ROOT/test/proofs/semantic_regions/region_annotations_and_owners/check_view_return_generic_owner_identity.py"
python3 "$ROOT/test/parity/semantic_analysis/compiler_atom_checks/compiler_atoms_smoke.py" \
  semantic annotation_chains pymodule_struct_typedef try_fallback_source authority_coverage \
  authority_annotation_index iterator_alias_resolution \
  holder_view_wrappers holder_comprehension_alias try_fallible_entry \
  catch_marker_identity region_false_guard \
  catch_totality_offset_identity \
  errorset_wrapper_return_visibility \
  cast_constant_truncated
