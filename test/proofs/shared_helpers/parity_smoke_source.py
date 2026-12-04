"""Read parity smoke checks together with their explicitly sourced case files."""
from __future__ import annotations

import ast
from pathlib import Path
import re


# A sourced fragment is named from the repository root: "$ROOT/test/parity/<area>/<name>.sh".
SHELL_CASE = re.compile(r'^\s*source "\$(?:ROOT|REPO_ROOT)/(test/parity/[a-zA-Z0-9_/]+\.sh)"\s*$', re.MULTILINE)
UNSAFE_DRIVER = 'python3 "$REPO_ROOT/test/parity/ownership_and_borrowing/unsafe_capabilities/unsafe_grant_scope_cases.py"'


def repository_root(smoke: Path) -> Path:
    """Return the folder that holds the test/parity folder the smoke lives in."""
    for folder in smoke.parents:
        if folder.name == "parity" and folder.parent.name == "test":
            return folder.parent.parent
    raise ValueError(f"parity smoke is not below a test/parity folder: {smoke}")


def parity_smoke_inputs(path: Path) -> list[Path]:
    """Return the exact source files used by supported, local smoke fragments."""
    result = []
    active = set()

    def visit(current: Path) -> None:
        current = current.resolve()
        if current in active:
            raise ValueError(f"cyclic parity smoke include: {current}")
        if current in result:
            return
        active.add(current)
        result.append(current)
        text = current.read_text()
        for match in SHELL_CASE.finditer(text):
            visit(repository_root(current) / match.group(1))
        if UNSAFE_DRIVER in text:
            driver = current.parent / "unsafe_grant_scope_cases.py"
            visit(driver)
            tree = ast.parse(driver.read_text())
            for node in tree.body:
                if isinstance(node, ast.ImportFrom) and node.module and node.module.startswith("unsafe_grant_"):
                    visit(driver.parent / (node.module + ".py"))
        active.remove(current)

    visit(path)
    return result


def read_parity_smoke_source(path: Path) -> str:
    """Read a smoke and its case sources for source-bound fixture checks."""
    return "\n".join(source.read_text() for source in parity_smoke_inputs(path))
