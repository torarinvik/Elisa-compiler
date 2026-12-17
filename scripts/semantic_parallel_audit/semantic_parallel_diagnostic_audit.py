#!/usr/bin/env python3
"""Reject omitted or miscopied fields in parallel Diagnostic ownership transfers and in the
encoding forked checks send their diagnostics in."""
from pathlib import Path
import re


def diagnostic_literal(section: str) -> str:
    """Return a Diagnostic initializer body, respecting nested effect-set braces."""
    marker = section.find("Diagnostic{")
    assert marker >= 0, "missing Diagnostic initializer"
    opening = marker + len("Diagnostic")
    depth = 0
    in_string = False
    escaped = False
    in_comment = False
    for index in range(opening, len(section)):
        char = section[index]
        if in_comment:
            if char == "\n":
                in_comment = False
            continue
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            continue
        if char == "#":
            in_comment = True
        elif char == '"':
            in_string = True
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return section[opening + 1:index]
    raise AssertionError("unterminated Diagnostic initializer")


# One effect in a `can` row, such as `Unsafe.Alias` or `Global{Read,Write}`.
EFFECT = r"\w+(?:\.\w+)*(?:\{[^{}]*\})?"


def normalized_expression(expression: str) -> str:
    """Ignore harmless grouping and explicit effect rows around an initializer call."""
    value = expression.rstrip(",").strip()
    if value.startswith("(") and value.endswith(")"):
        value = value[1:-1].strip()
    value = re.sub(rf"\s+can\s+{EFFECT}(?:\s*,\s*{EFFECT})*$", "", value)
    return value


def diagnostic_payload_base_type(type_expression: str) -> str:
    """Ignore a field's region annotation when classifying its payload ownership."""
    value = re.sub(r"^mutable\s+", "", type_expression.strip())
    return re.sub(r"\s+@[A-Za-z_]\w*$", "", value)


def function_section(source: str, name: str) -> str:
    """Extract one source function without relying on an adjacent comment heading."""
    lines = source.splitlines()
    start = next((index for index, line in enumerate(lines)
                  if re.match(r"^[ \t]*def " + re.escape(name) + r"(?:\[[^\]]*\])?\(", line)), None)
    assert start is not None, f"missing {name} function"
    indent = len(lines[start]) - len(lines[start].lstrip())
    end = start + 1
    while end < len(lines):
        line = lines[end]
        if line.strip() and not line.lstrip().startswith("#") and len(line) - len(line.lstrip()) <= indent:
            break
        end += 1
    return "\n".join(lines[start:end])


POSITION_FIELDS = ("line", "column", "offset", "end_line", "end_column", "end_offset")


def list_literal(section: str) -> list:
    """The top-level items of the one list literal SECTION returns."""
    body = section[section.index("[", section.index("can ")) + 1:section.rindex("]")]
    return [item.strip() for item in body.split(",") if item.strip()]


def check_forked_encoding(source: str, field_types: dict, texts: list) -> None:
    """Every field goes through diagnostic_numbers or diagnostic_texts, and
    diagnostic_push_parts reads each back from the place it was written to."""
    numbers = list_literal(function_section(source, "diagnostic_numbers"))
    sent_texts = list_literal(function_section(source, "diagnostic_texts"))
    expected_numbers = []
    for name, kind in field_types.items():
        if kind == "Ast::Pos":
            expected_numbers.extend(f"diagnostic.{name}.{part}" for part in POSITION_FIELDS)
        elif kind == "DiagnosticKind":
            expected_numbers.append(f"diagnostic.{name}.u32()")
        elif kind == "u32":
            expected_numbers.append(f"diagnostic.{name}")
    assert sorted(numbers) == sorted(expected_numbers), "forked: diagnostic_numbers does not cover exactly the numeric fields"
    assert sorted(sent_texts) == sorted(f"diagnostic.{name}" for name in texts), "forked: diagnostic_texts does not cover exactly the text fields"
    counts = dict(re.findall(r"const (FORKED_PASS_(?:NUMBER|TEXT)_FIELDS): usize = (\d+)", source))
    assert int(counts["FORKED_PASS_NUMBER_FIELDS"]) == len(numbers), "forked: FORKED_PASS_NUMBER_FIELDS is not the number count"
    assert int(counts["FORKED_PASS_TEXT_FIELDS"]) == len(sent_texts), "forked: FORKED_PASS_TEXT_FIELDS is not the text count"
    literal = diagnostic_literal(function_section(source, "diagnostic_push_parts"))
    position = re.search(r"pos: Ast::Pos\{([^}]*)\}", literal)
    assert position, "forked: diagnostic_push_parts does not build the position"
    read = dict(re.findall(r"(\w+): (numbers\[\d+\](?:\.u16\(\)\.DiagnosticKind\(\))?|par_pass_parent_view\(table, first(?: \+ \d+)?\))", literal.replace(position.group(0), "")))
    read.update({f"pos.{part}": value for part, value in re.findall(r"(\w+): (numbers\[\d+\])", position.group(1))})
    for index, written in enumerate(numbers):
        path = written[len("diagnostic."):].removesuffix(".u32()")
        conversion = ".u16().DiagnosticKind()" if written.endswith(".u32()") else ""
        assert read.get(path) == f"numbers[{index}]{conversion}", f"forked: diagnostic_push_parts misreads {path}"
    for index, written in enumerate(sent_texts):
        path = written[len("diagnostic."):]
        assert read.get(path) == (f"par_pass_parent_view(table, first + {index})" if index else "par_pass_parent_view(table, first)"), f"forked: diagnostic_push_parts misreads {path}"


def main() -> None:
    root = Path(__file__).resolve().parents[2]
    types = (root / "src/semantic/symbol_table/semantic_types.elisa").read_text()
    runner = (root / "src/semantic/semantic_parallel.elisa").read_text()
    body = types.split("        struct Diagnostic:\n", 1)[1].split("        # Fresh, empty table.", 1)[0]
    fields = dict(re.findall(r"^            (\w+): (?:mutable )?([^=\n]+)", body, re.M))
    field_types = {name: diagnostic_payload_base_type(kind) for name, kind in fields.items()}
    assert all(kind in {"sview", "u32", "Ast::Pos", "DiagnosticKind"} for kind in field_types.values()), "new Diagnostic payload type requires ownership review"
    texts = [name for name, kind in field_types.items() if kind == "sview"]
    source_texts = [name for name in texts if fields[name].strip().endswith(" @source")]
    parent = runner.split("        def par_pass_parent_diagnostic", 1)[1].split("        def par_pass_worker", 1)[0]
    worker = runner.split("        def par_pass_worker", 1)[1].split("        # True when", 1)[0]
    copies = re.findall(r"table <- par_pass_parent_text\(source\.(\w+), table\)", parent)
    assert len(copies) == len(set(copies)), "duplicate parent text copy"
    assert set(copies) == set(texts), "parent backing copies do not cover exactly the sview fields"
    for label, section in [("parent", parent), ("worker", worker)]:
        literal = diagnostic_literal(section)
        assignments = re.findall(r"^\s*(\w+): ([^\n]+?)(?:,)?$", literal, re.M)
        assert len(assignments) == len(fields), f"{label}: missing or duplicate Diagnostic fields"
        values = dict(assignments)
        assert set(values) == set(fields), f"{label}: Diagnostic field coverage changed"
        for name in fields:
            if name not in texts:
                expected = f"source.{name}"
            elif label == "worker":
                expected = f"par_pass_job_text(&job.arena, source.{name})"
            else:
                expected = f"par_pass_parent_view(table, first + {copies.index(name)})"
            assert normalized_expression(values[name]) == expected, f"{label}: incorrect copy of {name}"
    api_candidates = (
        root / "src/semantic/semantic_api.elisa",
        root / "src/semantic/semantic_api/diagnostic_output.elisa",
    )
    api_path = next(
        (path for path in api_candidates
         if path.is_file() and re.search(
             r"^[ \t]*def diagnostic_export(?:\[[^\]]*\])?\(",
             path.read_text(), re.M)),
        api_candidates[0],
    )
    api = api_path.read_text()
    exported = function_section(api, "diagnostic_export")
    literal = diagnostic_literal(exported)
    assignments = re.findall(r"^\s*(\w+): ([^\n]+?)(?:,)?$", literal, re.M)
    assert len(assignments) == len(fields), "export Diagnostic field coverage changed"
    values = dict(assignments)
    assert set(values) == set(fields), "export Diagnostic fields changed"
    for name in fields:
        if name in source_texts:
            expected = f"diagnostic_output_source_text(source.{name}, source_text_buffers)"
        elif name in texts:
            expected = f"diagnostic_output_text(source.{name}, text_buffers)"
        else:
            expected = f"source.{name}"
        assert normalized_expression(values[name]) == expected, f"export: incorrect copy of {name}"
    check_forked_encoding((root / "src/semantic/semantic_api/forked_passes.elisa").read_text(), field_types, texts)
    print(f"parallel Diagnostic ownership audit: {len(fields)} fields, {len(texts)} text payloads covered")


if __name__ == "__main__":
    main()
