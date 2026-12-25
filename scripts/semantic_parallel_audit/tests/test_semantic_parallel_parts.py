"""Verify the checks on the parts of the semantic pipeline that forks run ahead."""
from pathlib import Path
import sys
import unittest

# The modules under test live one folder up, in scripts/semantic_parallel_audit/.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import semantic_parallel_parts as parts

PIPELINE = ["def check_full_into_pipeline(table):",
            "    table <- first(table)",
            "    forked_part_ahead(&parts, PipelinePart.Late, table, pool)",
            "    if forked_parts_in_front(&parts):",
            "        table <- between(table)",
            "    if forked_part_is_due(&parts, PipelinePart.Late, table):",
            "        table <- late(table)",
            "        forked_part_done(&parts, table)",
            "    table <- last(table)"]
ADDS = "table.diagnostics <- table.diagnostics.push(Diagnostic{kind: DiagnosticKind.%s})"


def problems(heeds="", pipeline=PIPELINE, **functions):
    """The problems of PIPELINE where FUNCTIONS: name -> (body lines, callees, writes)."""
    functions = {name: functions.get(name, ([], [], [])) for name in ("first", "between", "late", "last", *functions)}
    functions["forked_part_heeds"] = ([f"PipelinePart.Late -> kind in {{{heeds}}}"] if heeds else [], [], [])
    info = {name: (set(writes), False, set(callees)) for name, (_body, callees, writes) in functions.items()}
    defs = {name: [{"body": [line + "\n" for line in body], "params": "table: lmut SymbolTable", "file": "x.elisa"}]
            for name, (body, _callees, _writes) in functions.items()}
    return parts.part_problems(info, defs, pipeline, 0, len(pipeline), {}, set(), {})


class PartTests(unittest.TestCase):
    def test_adding_diagnostics_is_allowed(self):
        self.assertEqual(problems(between=([ADDS % "Early"], [], []), late=([ADDS % "Late"], [], [])), [])

    def test_a_kind_that_a_part_looks_at_must_be_heeded(self):
        late = (["seen: bool = any found in table.diagnostics where found.kind == DiagnosticKind.Early"], [], [])
        between = ([ADDS % "Early"], [], [])
        self.assertIn("looks at ['Early']", problems(between=between, late=late)[0])
        self.assertEqual(problems(heeds="DiagnosticKind.Early", between=between, late=late), [])
        self.assertEqual(problems(last=between, late=late), [])

    def test_a_check_whose_result_is_kept_beside_the_table_counts(self):
        late = (["seen: bool = any found in table.diagnostics where found.kind == DiagnosticKind.Early"], [], [])
        kept = [line.replace("table <- late(", "origins: Origins = late(") for line in PIPELINE]
        self.assertIn("looks at ['Early']", problems(pipeline=kept, between=([ADDS % "Early"], [], []), late=late)[0])
        kept = [line.replace("table <- between(", "origins: Origins = between(") for line in PIPELINE]
        self.assertIn("looks at ['Early']", problems(pipeline=kept, between=([ADDS % "Early"], [], []), late=late)[0])

    def test_a_field_that_the_pipeline_stores_must_not_cross_a_part(self):
        stores = [line.replace("table <- between(table)", "table.scratch <- found") for line in PIPELINE]
        self.assertIn("late reads scratch", problems(pipeline=stores, late=(["return table.scratch.count"], [], []))[0])

    def test_a_kind_that_a_predicate_names_counts(self):
        late = (["continue if not explains(table.diagnostics[row].kind)"], [], [])
        told = (["kind in {DiagnosticKind.Early, DiagnosticKind.Other}"], [], [])
        self.assertIn("looks at ['Early']", problems(between=([ADDS % "Early"], [], []), late=late, explains=told)[0])

    def test_a_kind_that_the_caller_names_counts(self):
        helper = (["any found in table.diagnostics where found.kind == kind and found.line == line"], [], [])
        late = (["return if has_kind(table, DiagnosticKind.Early)"], ["has_kind"], [])
        self.assertIn("looks at ['Early']", problems(between=([ADDS % "Early"], [], []), late=late, has_kind=helper)[0])

    def test_a_check_that_compares_with_what_it_adds_looks_at_that(self):
        late = (["repeated: bool = any found in table.diagnostics where found.kind == added.kind", ADDS % "Both"], [], [])
        self.assertIn("looks at ['Both']", problems(between=([ADDS % "Both"], [], []), late=late)[0])
        self.assertEqual(problems(between=([ADDS % "Early"], [], []), late=late), [])

    def test_reading_every_diagnostic_is_refused_and_reading_what_was_added_is_not(self):
        self.assertIn("of any kind", problems(late=(["return table.diagnostics.count > 0"], [], []))[0])
        self.assertIn("of any kind", problems(late=(["any found in table.diagnostics where found.kind != DiagnosticKind.Early"], [], []))[0])
        own = ["mark: usize = table.diagnostics.count", "for read in mark..<table.diagnostics.count |table|:",
               "    row: Diagnostic = table.diagnostics[read]", "table.diagnostics <- table.diagnostics.truncate(mark)"]
        self.assertEqual(problems(late=(own, [], [])), [])

    def test_asking_for_a_type_row_must_be_noted(self):
        rows = {"interned_type_id": ([], [], []), "asked_type_id": ([], ["interned_type_id"], [])}
        self.assertIn("without noting a miss", problems(late=([], ["interned_type_id"], []), **rows)[0])
        self.assertEqual(problems(late=([], ["asked_type_id"], []), **rows), [])

    def test_fields_must_not_cross_a_part(self):
        writes, reads = (["table.scratch <- found"], [], ["scratch"]), (["return table.scratch.count"], [], [])
        self.assertIn("late reads scratch", problems(between=writes, late=reads)[0])
        self.assertIn("writes scratch, which last reads", problems(late=writes, last=reads)[0])
        self.assertEqual(problems(first=writes, late=reads), [])

    def test_a_part_must_have_a_fork_and_a_place(self):
        entries = [(0, "other", [], "forked_part_ahead(&parts, PipelinePart.Late, table, pool)")]
        self.assertEqual(parts.parts_of(entries), {"Late": (0, None, [])})


if __name__ == "__main__":
    unittest.main()
