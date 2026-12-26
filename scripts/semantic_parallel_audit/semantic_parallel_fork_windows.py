#!/usr/bin/env python3
"""Check the forked checks of the semantic pipeline (src/semantic/semantic_api/forked_passes.elisa).

A forked check runs in a child process on the table as it stands at its place in the
pipeline, while the parent runs the statements after it up to its join (the window). The
join puts the check's diagnostics at the fork's boundary and interns its type rows again in
their serial order. The result is the serial one when:

- the check only appends diagnostics: it truncates none but those it added since a mark
  it took, and edits or drops none;
- no statement in the window reads every diagnostic, or one of a kind the check can add;
  writes an earlier diagnostic; or drops one other than through diagnostics_drop_marked,
  which keeps every fork's boundary in place;
- where the check can intern type rows, no statement in the window asks whether a type
  row exists without interning it: the check's rows are not there until the parent next
  interns one;
- nothing after the fork reads a table field the check writes, other than the
  diagnostics and the type-row and text caches, unless the check restores the field:
  those writes stay in the child.

A diagnostics read counts as filtered when its line, or for a loop or element read the
function around it, compares `.kind` with named kinds.
"""
import os
import re

FORK_RE = re.compile(r"^\s*(\w+): ForkedPass = forked_pass_begin\(table\)\s*$")
RUNS_HERE_RE = re.compile(r"^\s*if forked_pass_runs_here\(&(\w+)\):\s*$")
SEND_RE = re.compile(r"^\s*forked_pass_send\(&(\w+), table\)")
JOIN_RE = re.compile(r"^\s*forked_pass_join\(move (\w+), table\)")
TABLE_CALL_RE = re.compile(r"^\s*table <- (\w+)\(")
CALLED_RE = re.compile(r"\b(\w+)\(")
PAR_RUN_RE = re.compile(r"^\s*table <- par_pass_run\(.*?,\s*(\d+),\s*(\d+)\)")
ARM_RE = re.compile(r"table <- (\w+)\(.*\bif pass_id == (\d+)\b")

DIAGNOSTICS_RE = re.compile(r"\bdiagnostics\b")
KIND_RE = re.compile(r"DiagnosticKind\.(\w+)")
FILTER_RE = re.compile(r"\.kind\s*[!=]=\s*DiagnosticKind\.(\w+)")
MARK_RE = re.compile(r"^\s*(\w+)\s*(?::\s*\w+)?\s*=\s*\w+\.diagnostics\.count\s*$")
APPEND_RE = re.compile(r"^\s*(?:\w+\.diagnostics\s*<-\s*)?\w+\.diagnostics\.(?:push|extend)\(")
TRUNCATE_RE = re.compile(r"\.diagnostics\.truncate\((\w+)\)")
INDEX_WRITE_RE = re.compile(r"\.diagnostics\[[^\]]*\]\s*<-")
REPLACE_RE = re.compile(r"\.diagnostics\s*<-")
ELEMENT_RE = re.compile(r"\.diagnostics\[|\bin\s+(?:0\.\.<\s*)?\w+\.diagnostics\b")

# The fork runtime and the helper that drops diagnostics keep the boundaries themselves.
DROP = "diagnostics_drop_marked"
INTERNING = {"intern_type", "intern_type_one", "intern_type_with_region_id"}
LOOKUPS = {"interned_type_id", "interned_plain_type_id", "existing_region_type_id", "existing_type_id"}
# Caches the join rebuilds (type rows) or that only deduplicate (joined text).
CACHES = {
    "type_row_kind", "type_row_name", "type_row_elem_start", "type_row_elem_count", "type_row_region_ids",
    "type_elem_pool", "type_row_heads", "type_row_next", "joined_text_rows", "joined_text_next",
    "joined_text_heads", "open_forks",
}


def closure(info, root, stop=frozenset()):
    """Every function ROOT reaches, without entering STOP."""
    seen, pending = set(), [root]
    while pending:
        name = pending.pop()
        if name in seen or name not in info or name in stop:
            continue
        seen.add(name)
        pending.extend(info[name][2])
    return seen


def code_lines(defs, name):
    for body in defs.get(name, ()):
        for line in body["body"]:
            yield line.split("#")[0].rstrip()


def diagnostic_use(defs, name):
    """(kinds read or None for all, the first rewrite or None) in NAME's own body."""
    lines = list(code_lines(defs, name))
    marks = {match.group(1) for line in lines for match in [MARK_RE.match(line)] if match}
    function_filters = {kind for line in lines for kind in FILTER_RE.findall(line)}
    kinds = set()
    for line in lines:
        if not DIAGNOSTICS_RE.search(line) or MARK_RE.match(line):
            continue
        if APPEND_RE.match(line) and "truncate" not in line:
            continue
        truncated = TRUNCATE_RE.search(line)
        if truncated:
            if truncated.group(1) in marks:
                continue
            return kinds, line.strip()
        if INDEX_WRITE_RE.search(line) or REPLACE_RE.search(line):
            return kinds, line.strip()
        line_filters = set(FILTER_RE.findall(line))
        if line_filters:
            kinds |= line_filters
            continue
        if ELEMENT_RE.search(line) and function_filters:
            kinds |= function_filters
            continue
        # Counting or slicing only what this function appended since its own mark.
        if marks and any(re.search(r"\b" + re.escape(mark) + r"\b", line) for mark in marks):
            continue
        return None, None
    return kinds, None


def window_problem(info, defs, name, emitted, check_interns, lookup_readers, runtime):
    """Why statement NAME may not run in the window of a check that can add EMITTED."""
    reached = closure(info, name, runtime | {DROP})
    if check_interns and reached & lookup_readers:
        return "looks up type rows via " + ",".join(sorted(reached & lookup_readers))
    for function in sorted(reached):
        kinds, rewrite = diagnostic_use(defs, function)
        if rewrite:
            return f"rewrites earlier diagnostics in {function}: {rewrite[:100]}"
        if kinds is None:
            return f"reads every diagnostic in {function}"
        if kinds & emitted:
            return f"reads {sorted(kinds & emitted)} in {function}"
    return None


def check_problems(info, defs, check, runtime):
    """Why CHECK may not run forked: it must only append diagnostics, or truncate its own."""
    reached = closure(info, check, runtime)
    if DROP in reached:
        return [f"{check} drops diagnostics"]
    problems = []
    for function in sorted(reached):
        _kinds, rewrite = diagnostic_use(defs, function)
        if rewrite:
            problems.append(f"{check} rewrites diagnostics in {function}: {rewrite[:100]}")
    return problems


def restored(defs, function, field, default, written_elsewhere):
    """True where FUNCTION leaves FIELD as it found it: it saves the field and assigns the
    saved value back, or, where nothing else writes the field so that it holds its declared
    DEFAULT whenever the check starts, resets it to DEFAULT in a `defer` block."""
    lines = list(code_lines(defs, function))
    text = "\n".join(lines)
    write = r"\w+\." + re.escape(field) + r"\s*<-\s*"
    saved = re.findall(r"(\w+)\s*(?::[^=\n]+)?=\s*\w+\." + re.escape(field) + r"\s*$", text, re.M)
    if any(re.search(write + re.escape(local) + r"\s*$", text, re.M) for local in saved):
        return True
    if written_elsewhere or default is None:
        return False
    return any(re.search(write + re.escape(default) + r"\s*$", inner) for inner in defer_blocks(lines))


def defer_blocks(lines):
    """The lines of every `defer block:` in LINES."""
    for index, line in enumerate(lines):
        if not re.match(r"^\s*defer block:\s*$", line):
            continue
        indent = len(line) - len(line.lstrip())
        for inner in lines[index + 1:]:
            if inner.strip() and len(inner) - len(inner.lstrip()) <= indent:
                break
            yield inner


def side_state_problems(info, defs, check, runtime, later_reached, defaults):
    """Fields CHECK writes that code after its fork reads."""
    reached = closure(info, check, runtime)
    problems = []
    fields = {tag for function in reached for tag in info[function][0] if re.fullmatch(r"[a-z_0-9]+", tag)} - CACHES - {"diagnostics"}
    for field in sorted(fields):
        writers = [function for function in reached if field in info[function][0]]
        written_elsewhere = any(field in info[function][0] for function in set(info) - reached)
        if all(restored(defs, function, field, defaults.get(field), written_elsewhere) for function in writers):
            continue
        pattern = re.compile(r"\.\s*" + re.escape(field) + r"\b")
        # Code after the fork, and any other function that is handed a table.
        candidates = later_reached | {function for function, bodies in defs.items() if function not in reached
                                      and any("SymbolTable" in body.get("params", "") for body in bodies)}
        readers = sorted(function for function in candidates
                         if any(pattern.search(line) for line in code_lines(defs, function)))
        if readers:
            problems.append(f"{check} writes {field}, which {readers[0]} reads after the fork")
    return problems


def pipeline_entries(source_lines, start, end, arms):
    """The pipeline's statements in order: (line, kind, names, text) with kind one of
    'fork', 'join', 'call' (names: the passes it runs) or 'other'."""
    entries = []
    line = start + 1
    while line < end:
        code = source_lines[line].split("#")[0].rstrip()
        stripped = code.strip()
        if not stripped or stripped.startswith("PhaseTimer"):
            line += 1
            continue
        fork = FORK_RE.match(code)
        if fork:
            entries.append((line, "fork", [fork.group(1)], stripped))
            line += 1
            continue
        join = JOIN_RE.match(code)
        if join:
            entries.append((line, "join", [join.group(1)], stripped))
            line += 1
            continue
        if RUNS_HERE_RE.match(code) or SEND_RE.match(code):
            line += 1
            continue
        batch = PAR_RUN_RE.match(code)
        if batch:
            first, count = int(batch.group(1)), int(batch.group(2))
            entries.append((line, "call", [arms[index] for index in range(first, first + count) if index in arms], stripped))
        elif TABLE_CALL_RE.match(code):
            entries.append((line, "call", [TABLE_CALL_RE.match(code).group(1)], stripped))
        else:
            entries.append((line, "other", [], stripped))
        line += 1
    return entries


def functions_of(entry, info):
    """The functions that a statement of the pipeline calls, also where it keeps a result beside the
    table: `origins: Origins = check_calls(file, table)`."""
    _line, kind, names, text = entry
    return names if kind == "call" else [name for name in CALLED_RE.findall(text) if name in info]


def fork_problems(info, defs, source_lines, start, end, arms, runtime, defaults):
    """Every reason the pipeline's forked checks may differ from a serial run."""
    entries = pipeline_entries(source_lines, start, end, arms)
    lookup_readers = {name for name in info if name not in INTERNING | LOOKUPS and info[name][2] & LOOKUPS} - runtime
    problems = []
    forks = [(index, entry) for index, entry in enumerate(entries) if entry[1] == "fork"]
    for position, (index, entry) in enumerate(forks):
        handle = entry[2][0]
        following = entries[index + 1] if index + 1 < len(entries) else None
        if following is None or following[1] != "call" or len(following[2]) != 1:
            problems.append(f"line {entry[0]}: fork {handle} must run exactly one check")
            continue
        check = following[2][0]
        joins = [later for later, other in enumerate(entries) if other[1] == "join" and other[2] == [handle]]
        if len(joins) != 1 or joins[0] < index:
            problems.append(f"line {entry[0]}: fork {handle} must be joined once, after it begins")
            continue
        problems.extend(check_problems(info, defs, check, runtime))
        emitted = {kind for function in closure(info, check, runtime) for line in code_lines(defs, function) for kind in KIND_RE.findall(line)}
        check_interns = bool(closure(info, check, runtime) & INTERNING)
        for between in entries[index + 2:joins[0]]:
            line, kind, _names, text = between
            if kind == "other":
                if DIAGNOSTICS_RE.search(text):
                    problems.append(f"line {line}: in the window of {check}, the pipeline touches diagnostics: {text[:100]}")
                    continue
            for name in functions_of(between, info) if kind in ("call", "other") else ():
                if name in runtime:
                    continue
                why = window_problem(info, defs, name, emitted, check_interns, lookup_readers, runtime)
                if why:
                    problems.append(f"line {line}: {name} runs in the window of {check} but {why}")
        later_reached = set()
        for later in entries[index + 2:]:
            if later[1] in ("call", "other"):
                for name in functions_of(later, info):
                    later_reached |= closure(info, name, runtime)
        problems.extend(side_state_problems(info, defs, check, runtime, later_reached, defaults))
    return problems


def main(services):
    """Run the check against the compiler's own pipeline; return the problems found."""
    return with_pipeline(services, fork_problems)


def with_pipeline(services, problems_of):
    """PROBLEMS_OF the compiler's own pipeline."""
    info = services["tree_analysis"]()
    defs = services["parse_functions"]()[0]
    source_lines, start, end, _params = services["pipeline_statements"]()
    arms = {}
    with open(services["PASSES"], encoding="utf-8") as passes:
        for line in passes:
            match = ARM_RE.search(line)
            if match:
                arms[int(match.group(2))] = match.group(1)
    runtime = {name for name, bodies in defs.items()
               if any(body.get("file", "").endswith(("forked_passes.elisa", "forked_parts.elisa", "forked_effects.elisa")) for body in bodies)} - {DROP}
    return problems_of(info, defs, source_lines, start, end, arms, runtime, table_defaults(services["ROOT"]))


def table_defaults(root):
    """The declared default of each SymbolTable field that has one."""
    defaults = {}
    folder = os.path.join(root, "src", "semantic", "symbol_table")
    for name in sorted(os.listdir(folder)):
        if name.startswith("symbol_table_") and name.endswith(".elisa"):
            with open(os.path.join(folder, name), encoding="utf-8") as declarations:
                for line in declarations:
                    match = re.match(r"^\s+(\w+):[^=#]+=\s*(.+?)\s*$", line.split("#")[0])
                    if match:
                        defaults[match.group(1)] = match.group(2)
    return defaults
