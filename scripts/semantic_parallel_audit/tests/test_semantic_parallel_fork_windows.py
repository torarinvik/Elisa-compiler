"""Verify the checks on forked semantic checks and on the encoding of their diagnostics."""
from pathlib import Path
import sys
import unittest

# The modules under test live one folder up, in scripts/semantic_parallel_audit/.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import semantic_parallel_fork_windows as fork_windows
from semantic_parallel_diagnostic_audit import check_forked_encoding, function_section


def program(functions):
    """Analysis facts and definitions for FUNCTIONS: name -> (body lines, callees, writes)."""
    info = {name: (set(writes), False, set(callees)) for name, (_body, callees, writes) in functions.items()}
    defs = {name: [{"body": [line + "\n" for line in body], "params": "table: lmut SymbolTable", "file": "x.elisa"}]
            for name, (body, _callees, _writes) in functions.items()}
    return info, defs


def pipeline(window, after=()):
    """A pipeline that forks `check`, runs WINDOW, joins it, then runs AFTER."""
    lines = ["def check_full_into_pipeline(table):",
             "    forked: ForkedPass = forked_pass_begin(table)",
             "    if forked_pass_runs_here(&forked):",
             "        table <- check(table)",
             "        forked_pass_send(&forked, table)"]
    lines += [f"    table <- {name}(table)" for name in window]
    lines += ["    forked_pass_join(move forked, table)"]
    lines += [f"    table <- {name}(table)" for name in after]
    return lines


def problems(functions, window, after=(), defaults=None):
    info, defs = program(functions)
    lines = pipeline(window, after)
    return fork_windows.fork_problems(info, defs, lines, 0, len(lines), {}, set(), defaults or {})


CHECK = (["table.diagnostics <- table.diagnostics.push(Diagnostic{kind: DiagnosticKind.Emitted})"], [], [])


class ForkWindowTests(unittest.TestCase):
    def test_appending_statements_may_overlap(self):
        functions = {"check": CHECK, "other": (["table.diagnostics.push(Diagnostic{kind: DiagnosticKind.Other})"], [], [])}
        self.assertEqual(problems(functions, ["other"]), [])

    def test_reading_every_diagnostic_is_rejected(self):
        functions = {"check": CHECK, "counter": (["return table.diagnostics.count > 0"], [], [])}
        self.assertIn("reads every diagnostic", problems(functions, ["counter"])[0])

    def test_reading_an_emitted_kind_is_rejected_and_another_kind_is_not(self):
        reader = "seen: bool = any found in table.diagnostics where found.kind == DiagnosticKind.{}"
        self.assertIn("reads ['Emitted']", problems({"check": CHECK, "reader": ([reader.format("Emitted")], [], [])}, ["reader"])[0])
        self.assertEqual(problems({"check": CHECK, "reader": ([reader.format("Other")], [], [])}, ["reader"]), [])

    def test_own_marks_are_allowed_and_other_truncation_is_not(self):
        own = (["mark: usize = table.diagnostics.count", "table.diagnostics <- table.diagnostics.truncate(mark)"], [], [])
        other = (["table.diagnostics <- table.diagnostics.truncate(0)"], [], [])
        self.assertEqual(problems({"check": CHECK, "own": own}, ["own"]), [])
        self.assertIn("rewrites", problems({"check": CHECK, "other": other}, ["other"])[0])

    def test_drops_go_through_the_helper(self):
        dropping = (["dropped: darray[bool] = [found.kind == DiagnosticKind.Other for found in table.diagnostics]",
                     "table <- diagnostics_drop_marked(dropped, table)"], ["diagnostics_drop_marked"], [])
        helper = (["table.diagnostics <- kept"], [], [])
        in_place = (["table.diagnostics[0] <- found"], [], [])
        self.assertEqual(problems({"check": CHECK, "dropping": dropping, "diagnostics_drop_marked": helper}, ["dropping"]), [])
        self.assertIn("rewrites", problems({"check": CHECK, "in_place": in_place}, ["in_place"])[0])

    def test_the_forked_check_must_not_drop(self):
        check = (CHECK[0], ["diagnostics_drop_marked"], [])
        self.assertIn("drops diagnostics", problems({"check": check, "diagnostics_drop_marked": ([], [], [])}, [])[0])

    def test_row_lookups_wait_only_for_checks_that_intern(self):
        lookup = ([], ["existing_type_id"], [])
        interning = (CHECK[0], ["intern_type"], [])
        functions = {"lookup": lookup, "existing_type_id": ([], [], []), "intern_type": ([], [], [])}
        self.assertIn("looks up type rows", problems({**functions, "check": interning}, ["lookup"])[0])
        self.assertEqual(problems({**functions, "check": CHECK}, ["lookup"]), [])

    def test_side_state_read_after_the_fork_is_rejected_unless_restored(self):
        reader = (["return table.scratch.count"], [], [])
        writes = (["table.scratch <- found"], [], ["scratch"])
        saves = (["kept: darray[u32] = table.scratch", "table.scratch <- found", "table.scratch <- kept"], [], ["scratch"])
        resets = (["defer block:", "    table.scratch <- []", "table.scratch <- found"], [], ["scratch"])
        self.assertIn("writes scratch", problems({"check": writes, "reader": reader}, [], ["reader"])[0])
        self.assertEqual(problems({"check": saves, "reader": reader}, [], ["reader"]), [])
        self.assertEqual(problems({"check": resets, "reader": reader}, [], ["reader"], {"scratch": "[]"}), [])
        self.assertIn("writes scratch", problems({"check": resets, "reader": reader}, [], ["reader"], {"scratch": "[1]"})[0])

    def test_a_fork_must_be_joined(self):
        info, defs = program({"check": CHECK})
        lines = pipeline([])[:-1]
        found = fork_windows.fork_problems(info, defs, lines, 0, len(lines), {}, set(), {})
        self.assertIn("must be joined once", found[0])


class ForkedEncodingTests(unittest.TestCase):
    SOURCE = (Path(__file__).resolve().parents[3] / "src/semantic/semantic_api/forked_passes.elisa").read_text()
    TYPES = {"name": "sview", "line": "u32", "pos": "Ast::Pos", "kind": "DiagnosticKind"}

    def source(self, numbers, texts, parts):
        return "\n".join([
            "        const FORKED_PASS_NUMBER_FIELDS: usize = %d" % len(numbers),
            "        const FORKED_PASS_TEXT_FIELDS: usize = %d" % len(texts),
            "        def diagnostic_numbers(diagnostic: Diagnostic) -> darray[u32]:",
            "            can Memory.Allocate:",
            "                [" + ", ".join(numbers) + "]",
            "        def diagnostic_texts(diagnostic: Diagnostic) -> darray[sview]:",
            "            can Memory.Allocate:",
            "                [" + ", ".join(texts) + "]",
            "        def diagnostic_push_parts(numbers: darray[u32]&, first: usize, table: mutable SymbolTable&) -> void:",
            "            can Abort.Panic:",
            "                Diagnostic{",
        ] + ["                    " + part + "," for part in parts] + ["                }", ""])

    def encoding(self, kind_index=7):
        numbers = ["diagnostic.line"] + [f"diagnostic.pos.{part}" for part in fork_windows_position()] + ["diagnostic.kind.u32()"]
        position = ", ".join(f"{part}: numbers[{index + 1}]" for index, part in enumerate(fork_windows_position()))
        parts = ["line: numbers[0]", "pos: Ast::Pos{" + position + "}",
                 f"kind: numbers[{kind_index}].u16().DiagnosticKind()", "name: par_pass_parent_view(table, first)"]
        return self.source(numbers, ["diagnostic.name"], parts)

    def test_the_compiler_encoding_is_accepted(self):
        self.assertIn("def diagnostic_push_parts", function_section(self.SOURCE, "diagnostic_push_parts"))

    def test_a_matching_encoding_is_accepted_and_a_misread_one_is_not(self):
        check_forked_encoding(self.encoding(), self.TYPES, ["name"])
        with self.assertRaises(AssertionError):
            check_forked_encoding(self.encoding(kind_index=0), self.TYPES, ["name"])

    def test_a_missing_field_is_rejected(self):
        with self.assertRaises(AssertionError):
            check_forked_encoding(self.encoding(), {**self.TYPES, "state_code": "u32"}, ["name"])


def fork_windows_position():
    from semantic_parallel_diagnostic_audit import POSITION_FIELDS
    return POSITION_FIELDS


if __name__ == "__main__":
    unittest.main()
