#!/usr/bin/env python3
"""What the rebuild adds to the partition object cache's keys, and how it prunes the cache."""
from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile
import unittest

import stage1_part_cache

ROOT = Path(__file__).resolve().parents[2]


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


class EmitterRecipeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = tempfile.TemporaryDirectory()
        self.snapshot = Path(self.folder.name)
        write(self.snapshot / "src/backend/target_machine/emit.elisa", """extend Backend:
    def run_optimization() -> void:
        fold()

    def part_of_a_module() -> void:
        split()
""")
        write(self.snapshot / "src/backend/llvm_passes/fold.elisa",
              "extend Backend:\n    def fold() -> void:\n        strip_body(\"unused_name\")\n")
        write(self.snapshot / "src/backend/llvm_c_api/bridge.cpp", "bridge")
        self.write_driver()
        self.write_code_generator()
        write(self.snapshot / "src/semantic/check.elisa", "check")
        self.write_library()
        write(self.snapshot / "scripts/build_stage1_llvm_bridge.sh", "bridge")
        self.toolchain = {"clang_artifact": {"sha256": "c1"}, "dynamic_libraries": [{"sha256": "l1"}]}
        self.write_provenance()

    def tearDown(self) -> None:
        self.folder.cleanup()

    def write_driver(self, *others: str) -> None:
        """The program's first file, which includes the others."""
        names = ("std:runtime", "../backend/target_machine/emit", "../backend/llvm_passes/fold",
                 "../backend/expressions/fields", "../semantic/check", *others)
        write(self.snapshot / "src/driver/elisac.elisa", "".join(f'include "{name}.elisa"\n' for name in names))

    def write_provenance(self) -> None:
        write(self.snapshot / "bin/elisac-stage1.provenance.json", json.dumps({"llvm_toolchain": self.toolchain}))

    def write_code_generator(self, message: str = "no such field", limit: int = 4, body: str = "erase()",
                             condition: str = "LINUX") -> None:
        """A file of the code generator. The pass uses `strip_body` and, through it, `LIMIT`."""
        write(self.snapshot / "src/backend/expressions/fields.elisa", f"""extend Backend:
    const LIMIT: i64 = {limit}
    static if {condition}:
        def nothing() -> void:
            pass
    static else:
        def strip_body(name: sview) -> void:
            {body}

            count(LIMIT)

    def emit_field() -> void:
        call_runtime("list_grow")
        refuse("{message}")
""")

    def write_library(self, grown: str = "twice()", unused: str = "nothing()", comment: str = "Grow.") -> None:
        """The code generator names `list_grow` in a text; nothing names `unused`."""
        write(self.snapshot / "elisacore_std/runtime.elisa",
              f"# {comment}\ndef list_grow() -> void:\n    {grown}  # {comment}\n\ndef unused() -> void:\n    {unused}\n")

    def recipe(self) -> str:
        return stage1_part_cache.emitter_recipe(str(self.snapshot))

    def test_an_edit_outside_the_emitter_keeps_the_recipe(self) -> None:
        before = self.recipe()
        write(self.snapshot / "src/semantic/check.elisa", "edited")
        self.assertEqual(before, self.recipe())

    def test_a_text_in_the_code_generator_keeps_the_recipe(self) -> None:
        before = self.recipe()
        self.write_code_generator(message="the record has no such field")
        self.assertEqual(before, self.recipe())
        write(self.snapshot / "src/backend/expressions/new.elisa", "def emit_other() -> void:\n    pass\n")
        self.write_driver("../backend/expressions/new")
        self.assertEqual(before, self.recipe())

    def test_what_a_pass_uses_of_the_code_generator_changes_the_recipe(self) -> None:
        before = self.recipe()
        for change in ({"body": "keep()"}, {"limit": 5}, {"condition": "MACOS"}):
            self.write_code_generator(**change)
            self.assertNotEqual(before, self.recipe(), change)

    def test_the_emitter_of_this_tree(self) -> None:
        found = "\n".join(stage1_part_cache.emitter_definitions(str(ROOT)))
        for used in ("def strip_function_body(", "def sview_to_cstr(", "def add_function_string_attribute(",
                     "def late_scalar_cleanup(", "def arena_alloc"):
            self.assertTrue(used in found, used)
        # The tables of the types belong to the code generator alone.
        for other in ("def emit_branch_value(", "struct StructTable", "struct EnumTable"):
            self.assertFalse(other in found, other)

    def test_whoever_sets_llvm_up_is_a_part_of_the_emitter(self) -> None:
        found = "\n".join(stage1_part_cache.emitter_definitions(str(ROOT)))
        for path in stage1_part_cache.files_under(str(ROOT), "src/backend"):
            if not path.endswith(".elisa") or path.endswith("llvm_c.elisa"):
                continue
            for line in (ROOT / path).read_text().split("\n"):
                if "LLVMParseCommandLineOptions(" in line or "LLVMCreateTargetMachine(" in line:
                    self.assertTrue(line in found, path)

    def test_the_emitter_and_the_bridge_change_it(self) -> None:
        for path, text in (("src/backend/target_machine/emit.elisa", "def run_optimization() -> void:\n    fold()\n    fold()\n"),
                           ("src/backend/llvm_passes/fold.elisa", "def fold() -> void:\n    strip_body(\"other\")\n"),
                           ("src/backend/llvm_c_api/bridge.cpp", "edited"),
                           ("scripts/build_stage1_llvm_bridge.sh", "edited")):
            before = self.recipe()
            write(self.snapshot / path, text)
            self.assertNotEqual(before, self.recipe(), path)

    def test_a_library_function_that_only_a_text_names_changes_it(self) -> None:
        before = self.recipe()
        self.write_library(unused="something()")
        self.assertEqual(before, self.recipe())
        self.write_library(grown="thrice()")
        self.assertNotEqual(before, self.recipe())

    def test_a_library_file_that_the_compiler_does_not_include_keeps_the_recipe(self) -> None:
        before = self.recipe()
        write(self.snapshot / "elisacore_std/queues.elisa", "def list_grow() -> void:\n    wait()\n")
        self.assertEqual(before, self.recipe())
        self.write_driver("std:queues")
        self.assertNotEqual(before, self.recipe())

    def test_the_program_is_what_the_driver_includes(self) -> None:
        write(self.snapshot / "src/semantic/check.elisa", 'include "./rules/one.elisa"\n')
        write(self.snapshot / "src/semantic/rules/one.elisa", 'include "../check.elisa"\n')
        files = stage1_part_cache.program_files(str(self.snapshot))
        self.assertIn("src/semantic/rules/one.elisa", files)
        self.assertIn("elisacore_std/runtime.elisa", files)

    def test_a_comment_keeps_the_recipe(self) -> None:
        before = self.recipe()
        self.write_library(comment="Makes room.")
        self.assertEqual(before, self.recipe())

    def test_a_new_pass_changes_it_where_it_runs(self) -> None:
        before = self.recipe()
        write(self.snapshot / "src/backend/llvm_passes/new.elisa", "def new_pass() -> void:\n    pass\n")
        self.write_driver("../backend/llvm_passes/new")
        self.assertEqual(before, self.recipe())
        write(self.snapshot / "src/backend/llvm_passes/fold.elisa", "def fold() -> void:\n    new_pass()\n")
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
