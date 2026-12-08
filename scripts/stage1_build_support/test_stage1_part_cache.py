#!/usr/bin/env python3
"""What the rebuild adds to the partition object cache's keys, and how it prunes the cache."""
from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile
import unittest

import stage1_part_cache


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


class EmitterRecipeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = tempfile.TemporaryDirectory()
        self.snapshot = Path(self.folder.name)
        write(self.snapshot / "src/backend/target_machine/emit.elisa", "emit")
        write(self.snapshot / "src/semantic/check.elisa", "check")
        write(self.snapshot / "elisacore_std/runtime.elisa", "runtime")
        write(self.snapshot / "scripts/build_stage1_llvm_bridge.sh", "bridge")
        self.toolchain = {"clang_artifact": {"sha256": "c1"}, "dynamic_libraries": [{"sha256": "l1"}]}
        self.write_provenance()

    def tearDown(self) -> None:
        self.folder.cleanup()

    def write_provenance(self) -> None:
        write(self.snapshot / "bin/elisac-stage1.provenance.json", json.dumps({"llvm_toolchain": self.toolchain}))

    def recipe(self) -> str:
        return stage1_part_cache.emitter_recipe(str(self.snapshot))

    def test_an_edit_outside_the_emitter_keeps_the_recipe(self) -> None:
        before = self.recipe()
        write(self.snapshot / "src/semantic/check.elisa", "edited")
        self.assertEqual(before, self.recipe())

    def test_the_backend_the_standard_library_and_the_bridge_script_change_it(self) -> None:
        for path in ("src/backend/target_machine/emit.elisa", "elisacore_std/runtime.elisa",
                     "scripts/build_stage1_llvm_bridge.sh"):
            before = self.recipe()
            write(self.snapshot / path, "edited " + path)
            self.assertNotEqual(before, self.recipe(), path)

    def test_a_new_backend_file_changes_it(self) -> None:
        before = self.recipe()
        write(self.snapshot / "src/backend/new.elisa", "")
        self.assertNotEqual(before, self.recipe())

    def test_another_llvm_library_changes_it(self) -> None:
        before = self.recipe()
        self.toolchain["dynamic_libraries"][0]["sha256"] = "l2"
        self.write_provenance()
        self.assertNotEqual(before, self.recipe())


class PruneTests(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = tempfile.TemporaryDirectory()
        self.cache = Path(self.folder.name)

    def tearDown(self) -> None:
        self.folder.cleanup()

    def entry(self, name: str, size: int, used: float) -> Path:
        path = self.cache / name
        path.write_bytes(b"o" * size)
        os.utime(path, (used, used))
        return path

    def test_the_least_recently_used_objects_go_first(self) -> None:
        oldest = self.entry("a.o", 400, 1000)
        middle = self.entry("b.o", 400, 2000)
        newest = self.entry("c.o", 400, 3000)
        stage1_part_cache.prune(str(self.cache), 900, now=4000)
        self.assertFalse(oldest.exists())
        self.assertTrue(middle.exists())
        self.assertTrue(newest.exists())

    def test_a_cache_under_its_size_keeps_everything(self) -> None:
        kept = [self.entry(f"{name}.o", 100, 1000) for name in "abc"]
        stage1_part_cache.prune(str(self.cache), 1000, now=2000)
        self.assertTrue(all(path.exists() for path in kept))

    def test_only_old_staging_files_are_removed(self) -> None:
        now = 100000.0
        abandoned = self.entry("a.o.XXXXXX", 10, now - stage1_part_cache.STALE_STAGING_SECONDS - 1)
        in_progress = self.entry("b.o.123", 10, now - 5)
        stage1_part_cache.prune(str(self.cache), 1 << 20, now=now)
        self.assertFalse(abandoned.exists())
        self.assertTrue(in_progress.exists())


if __name__ == "__main__":
    unittest.main()
