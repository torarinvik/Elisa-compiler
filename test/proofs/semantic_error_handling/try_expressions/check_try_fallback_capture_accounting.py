"""Keep recursive try-fallback walks' mutable value-block captures explicit."""

from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[4]
# The recursive fallback walks were split into this module; keep the capture audit
# attached to the implementation file instead of the facade that includes it.
SOURCE = ROOT / "src/semantic/error_handling/raise_and_try/check_try_fallible/fallback_casts.elisa"
text = SOURCE.read_text(encoding="utf-8")

# Annotation arrays are read-only references. docs/119 E10 permits only
# mutable bindings in a value-block capture list; those inputs stay ordinary reads.
required = {
    "table",
    "module_index",
    "error_index",
    "function_positions",
}

for item, sequence in (
    ("argument", "arguments"),
    ("statement", "statements"),
    ("arm", "arms"),
    ("declaration", "declarations"),
):
    pattern = rf"for {item} in {sequence} \|([^|]+)\| -> table:"
    matches = re.findall(pattern, text)
    if not matches:
        raise SystemExit(f"expected at least one {item} fallback traversal")
    for route, capture_list in enumerate(matches, start=1):
        captures = {name.strip() for name in capture_list.split(",")}
        readonly = captures & {"annotations", "module_annotations"}
        if readonly:
            raise SystemExit(
                f"{item} fallback traversal {route} threads read-only inputs: {sorted(readonly)}"
            )
        missing = required - captures
        if missing:
            raise SystemExit(
                f"{item} fallback traversal {route} omits captures: {sorted(missing)}"
            )

print("try fallback capture accounting: every recursive value-block route captures mutable indexes")
