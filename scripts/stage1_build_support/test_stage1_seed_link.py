#!/usr/bin/env python3
"""Exercise the seed's link beside the bootstrap compiler without invoking either compiler stage.

A stand-in linker writes `linked:` followed by the bytes of the object it was given, and
records which object that was. Each test plays a bootstrap compiler that writes its object
in a particular way and checks which link the seed accepts.
"""
from __future__ import annotations

import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import threading
import time
import unittest

import wait_for_files


ROOT = Path(__file__).resolve().parents[2]

LINKER = textwrap.dedent("""\
    #!/usr/bin/env bash
    # Stand-in for clang: `... -o OUTPUT OBJECT ...`.
    set -euo pipefail
    while [[ "$1" != -o ]]; do shift; done
    output="$2" object="$3"
    printf '%s\\n' "$(basename "$object")" >>"$LINK_LOG"
    if [[ "${FAIL_SNAPSHOT_LINK:-0}" == 1 && "$object" == *snapshot* ]]; then
      echo "stand-in linker: refusing the snapshot" >&2
      exit 1
    fi
    { printf 'linked:'; cat "$object"; } >"$output"
    """)

HARNESS = textwrap.dedent("""\
    set -euo pipefail
    ROOT="$1" work="$2" writer="$3"
    . "$ROOT/scripts/platform.sh"
    . "$ROOT/scripts/stage1_build_support/elisac_stage1_seed_link.sh"
    ELISA_CLANG_TOOL="$work/linker"
    ELISA_LLVM_LIBS="" ELISA_LINK_EXE_FLAGS=""
    ELISA_SEED_STAGE_DIR="$work/stage"
    ELISA_SEED_LLVM_BRIDGE="$ELISA_SEED_STAGE_DIR/llvm_bridge.o"
    seed_object="$ELISA_SEED_STAGE_DIR/product.o"
    seed_object_snapshot="$ELISA_SEED_STAGE_DIR/product.snapshot.o"
    seed_early_link_messages="$ELISA_SEED_STAGE_DIR/early-link.stderr"
    seed_output="$work/product"
    seed_profile_hook_source="$work/hooks.c"
    seed_llvm_libdir="$work" seed_cxx_lib=-lc++
    seed_link_flags=(-flag) seed_link_extra_objects=("$ELISA_SEED_LLVM_BRIDGE") seed_rpath=()
    mkdir "$ELISA_SEED_STAGE_DIR"
    seed_link_when_object_lands &
    ELISA_SEED_EARLY_LINK_PID=$!
    case "$writer" in
      renamed)
        printf 'finished object' >"$seed_object.tmp"
        mv "$seed_object.tmp" "$seed_object"
        ;;
      in-place)
        printf 'finished' >"$seed_object"
        "$ELISA_TOOL_PYTHON" "$ROOT/scripts/stage1_build_support/wait_for_files.py" "$ELISA_SEED_STAGE_DIR" "$seed_object_snapshot"
        printf ' object' >>"$seed_object"
        ;;
    esac
    : >"$ELISA_SEED_LLVM_BRIDGE"
    : >"$ELISA_SEED_LLVM_BRIDGE.built"
    seed_finish_product_link
    """)


class WaitForFilesTests(unittest.TestCase):
    def test_returns_once_every_file_exists(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            first, second = Path(directory, "first"), Path(directory, "second")
            first.touch()
            threading.Timer(0.05, second.touch).start()
            started = time.monotonic()
            self.assertTrue(wait_for_files.wait_for_files(directory, [str(first), str(second)]))
            self.assertGreaterEqual(time.monotonic() - started, 0.04)

    def test_gives_up_when_the_working_directory_is_gone(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            working = Path(directory, "working")
            working.mkdir()
            threading.Timer(0.05, working.rmdir).start()
            self.assertFalse(wait_for_files.wait_for_files(str(working), [str(Path(directory, "never"))]))


class SeedLinkTests(unittest.TestCase):
    def link(self, writer: str, fail_snapshot_link: bool = False) -> tuple[str, list[str], str]:
        """The product, the objects linked in order, and what the seed printed."""
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            linker = work / "linker"
            linker.write_text(LINKER)
            linker.chmod(0o755)
            completed = subprocess.run(
                ["bash", "-c", HARNESS, "seed-link-test", str(ROOT), str(work), writer],
                env={
                    "PATH": os.environ["PATH"],
                    "HOME": os.environ.get("HOME", ""),
                    "LINK_LOG": str(work / "links"),
                    "FAIL_SNAPSHOT_LINK": "1" if fail_snapshot_link else "0",
                },
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            self.assertFalse((work / "stage" / "product.snapshot.o").exists())
            return (work / "product").read_text(), (work / "links").read_text().split(), completed.stderr

    def test_keeps_the_link_of_an_object_that_arrived_whole(self) -> None:
        product, links, _ = self.link("renamed")
        self.assertEqual(product, "linked:finished object")
        self.assertEqual(links, ["product.snapshot.o"])

    def test_links_again_when_the_object_grew_after_the_snapshot(self) -> None:
        product, links, _ = self.link("in-place")
        self.assertEqual(product, "linked:finished object")
        self.assertEqual(links, ["product.snapshot.o", "product.o"])

    def test_links_again_when_the_snapshot_link_failed(self) -> None:
        product, links, printed = self.link("renamed", fail_snapshot_link=True)
        self.assertEqual(product, "linked:finished object")
        self.assertEqual(links, ["product.snapshot.o", "product.o"])
        self.assertNotIn("refusing the snapshot", printed)


if __name__ == "__main__":
    unittest.main()
