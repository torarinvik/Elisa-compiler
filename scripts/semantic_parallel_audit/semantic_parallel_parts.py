"""Check the parts of the semantic pipeline that forks run ahead of their place
(src/semantic/semantic_api/forked_parts.elisa).

A part runs on the table as it stands at its forked_part_ahead, while the parent goes on with the
statements between there and the part's place. The result is the serial one, or is thrown away, when:

- forked_part_heeds names every kind of diagnostic that the part reads or changes and that a
  statement before its place can add;
- the part asks whether a type row exists, without interning it, only through the functions that
  keep note of a miss (src/semantic/resolution/types/asked_types.elisa);
- no statement between the fork and the part's place writes a table field that the part reads, and
  no statement after the part reads one that the part writes, other than the fields below and those
  that the part's fork sends (src/semantic/semantic_api/forked_effects.elisa).
"""
import re

import semantic_parallel_fork_windows as windows

AHEAD_RE = re.compile(r"^\s*forked_part_ahead\(&parts, PipelinePart\.(\w+),")
DUE_RE = re.compile(r"^\s*if forked_part_is_due\(&parts, PipelinePart\.(\w+), table\)")
DONE_RE = re.compile(r"^\s*forked_part_done\(&parts, table\)")
HEEDS_RE = re.compile(r"^\s*PipelinePart\.(\w+) -> kind in \{(.*)\}\s*$")
# The functions that ask for a type row and note a miss.
ASKING = {"asked_type_id", "asked_plain_type_id"}

# Fields that hold no result: each statement that uses one fills it for itself, or finds in it the
# same answer that it would work out.
WORKING_FIELDS = {
    # The locals of the function that a check is in, cleared where a check enters a function.
    "local_type_names", "local_type_ids", "local_struct_identities",
    "local_const_enum_owner_names", "local_const_enum_owner_modules",
    # The module that a check is in, which it sets where it enters a module.
    "current_module",
    # Set aside while a check walks other tables, and put back.
    "annotation_chains",
    # Indexes and rows worked out from facts that no check changes.
    "function_rows", "shared_function_keys", "assignment_types", "parallel_diagnostic_text",
}

# The parts whose forks send tables, with the function that names these.
SENDING = {"Effects": "exchange_effect_facts"}
SENT_RE = re.compile(r"^\s*table\.(\w+)(?:\.\w+)* <- exchanged_\w+\(")
# Indexes that the function above builds again from the tables sent, by the function that builds each.
REBUILT = {
    "index_effect_owner_rows": {"effect_owner_heads", "effect_owner_next", "effect_owner_tails", "effect_owner_indexed"},
    "index_effect_source_rows": {"effect_source_heads", "effect_source_next", "effect_source_tails", "effect_source_indexed"},
    "index_canonical_offsets": {"effect_canonical_offset_heads", "effect_canonical_offset_next"},
}
# Functions that only a fork runs, to fill for itself what checks between its beginning and its place
# note. They drop the diagnostics of these checks, so what a check reads of earlier ones decides
# nothing.
QUIET = {"note_facts_for_effects", "note_facts_for_ownership"}

# What a working field holds beside its rows: results that a check notes in it for later ones.
NOTED_IN_WORKING_FIELDS = ("received", "literals", "local_names", "threaded_assignments", "zipped_sources", "narrowed_names")


def parts_of(entries):
    """name -> (index of its fork, index of its place, indexes of its statements)."""
    ahead, due, current = {}, {}, None
    for index, (_line, kind, _names, text) in enumerate(entries):
        if match := AHEAD_RE.match(text):
            ahead[match.group(1)] = index
        elif match := DUE_RE.match(text):
            current = match.group(1)
            due[current] = (index, [])
        elif DONE_RE.match(text):
            current = None
        elif current:
            due[current][1].append(index)
    return {name: (ahead.get(name), *due.get(name, (None, []))) for name in {**ahead, **due}}


# What an index into the diagnostics, or a mark in them, is taken from.
MARK_RE = re.compile(r"^\s*(\w+)\s*:\s*(?:mutable )?usize = \w+\.diagnostics\.count\s*$")
MARK_FIELD_RE = re.compile(r"\b\w+: \w+\.diagnostics\.count[,}]")
FROM_MARK_RE = re.compile(r"\bfor (\w+) in (\w+)\.\.<\w+\.diagnostics\.count|^\s*(\w+): mutable usize = (\w+)\s*$")
INDEX_RE = re.compile(r"\.diagnostics\[(\w+)\]")
READ_RE = re.compile(r"\.diagnostics\b")
SAME_KIND_RE = re.compile(r"\.kind == \w+\.kind\b")
ASKED_KIND_RE = re.compile(r"\.kind == (\w+)\b(?![.:])")
ONLY_KIND_RE = re.compile(r"\.kind == DiagnosticKind\.(\w+)|continue if \w+\.kind != DiagnosticKind\.(\w+)")
# A predicate that is asked about the kind of a diagnostic.
KIND_ASKED_RE = re.compile(r"\b(\w+)\([^()]*\.kind\)")
KIND_SET_RE = re.compile(r"\.kind in \{([^}]*)\}")
STORED_RE = re.compile(r"\btable\.(\w+)(?:\.\w+)* <-")
# Stands for the kinds that the check itself can add.
ITS_OWN = "its own"
# Stands for the kinds that the callers name.
ASKED = "asked"


def named_kinds(line, defs):
    """The kinds that LINE restricts itself to."""
    kinds = {first or second for first, second in ONLY_KIND_RE.findall(line)}
    for predicate in KIND_ASKED_RE.findall(line):
        kinds |= {kind for told in windows.code_lines(defs, predicate) for kind in windows.KIND_RE.findall(told)} if predicate in defs else set()
    for listed in KIND_SET_RE.findall(line):
        kinds |= set(windows.KIND_RE.findall(listed))
    if SAME_KIND_RE.search(line):
        kinds.add(ITS_OWN)
    elif not kinds and (asked := ASKED_KIND_RE.search(line)) and asked.group(1) == "kind":
        kinds.add(ASKED)
    return kinds


def heeded_kinds(defs, name):
    """The kinds of the diagnostics that NAME reads, changes or drops; None for every kind."""
    lines = list(windows.code_lines(defs, name))
    marks = {match.group(1) for line in lines for match in [MARK_RE.match(line)] if match}
    # Indexes that begin at a mark reach only what was added since.
    since = {first or third for line in lines for first, second, third, fourth in FROM_MARK_RE.findall(line) if (second or fourth) in marks}
    of_function = set().union(*(named_kinds(line, defs) for line in lines)) if lines else set()
    kinds = set()
    for line in lines:
        if not READ_RE.search(line) or MARK_RE.match(line):
            continue
        if windows.APPEND_RE.match(line) and "truncate" not in line:
            continue
        rest = MARK_FIELD_RE.sub("", line)
        truncated = windows.TRUNCATE_RE.search(rest)
        if truncated:
            if truncated.group(1) in marks | since:
                continue
            return None
        indexes = set(INDEX_RE.findall(rest))
        if named := named_kinds(line, defs):
            kinds |= named
        elif indexes and indexes <= since or not READ_RE.search(rest):
            continue
        elif re.search(r"\bfor \w+ in (?:0|" + "|".join(marks or {"0"}) + r")\.\.<\w+\.diagnostics\.count \|", rest) and not indexes:
            # The loop's body is judged by its own lines.
            continue
        elif (indexes or windows.ELEMENT_RE.search(rest)) and of_function:
            kinds |= of_function
        elif marks and any(re.search(r"\b" + mark + r"\b", rest) for mark in marks):
            continue
        else:
            return None
    return kinds


def sent_fields(defs, part):
    """The fields that the fork of PART sends, and those that are built again from them."""
    lines = list(windows.code_lines(defs, SENDING[part])) if part in SENDING else []
    sent = {match.group(1) for line in lines for match in [SENT_RE.match(line)] if match}
    return sent.union(*(fields for name, fields in REBUILT.items() if any(name + "(" in line for line in lines)))


def part_problems(info, defs, source_lines, start, end, arms, runtime, defaults):
    """Every reason a part that ran ahead may differ from a serial run without being run again."""
    entries = windows.pipeline_entries(source_lines, start, end, arms)
    lookups = {name for name in info if name not in windows.INTERNING | windows.LOOKUPS | ASKING and info[name][2] & windows.LOOKUPS} - runtime
    heeds = {match.group(1): set(windows.KIND_RE.findall(match.group(2)))
             for line in windows.code_lines(defs, "forked_part_heeds") for match in [HEEDS_RE.match(line)] if match}
    closures, field_readers = {}, {}

    def reached(indexes):
        found = set()
        for index in indexes:
            for name in windows.functions_of(entries[index], info):
                if name not in closures:
                    closures[name] = windows.closure(info, name, runtime | {windows.DROP})
                found |= closures[name]
        return found

    def written(functions):
        fields = {}
        for function in functions:
            for field in info[function][0]:
                if re.fullmatch(r"[a-z_0-9]+", field) and field not in windows.CACHES | WORKING_FIELDS | {"diagnostics"}:
                    fields.setdefault(field, []).append(function)
        return {field for field, writers in fields.items()
                if not all(windows.restored(defs, function, field, defaults.get(field), False) for function in writers)}

    def readers(field, functions):
        if field not in field_readers:
            pattern = re.compile(r"\.\s*" + re.escape(field) + r"\b")
            field_readers[field] = {function for function in defs if any(pattern.search(line) for line in windows.code_lines(defs, function))}
        return sorted(field_readers[field] & functions)

    def emitted(functions):
        return {kind for function in functions for line in windows.code_lines(defs, function) for kind in windows.KIND_RE.findall(line)}

    everything = reached(range(len(entries)))
    outside = {function for function, bodies in defs.items() if function not in everything
               and any("SymbolTable" in body.get("params", "") for body in bodies)}
    problems = []
    for name, (fork, place, statements) in parts_of(entries).items():
        if fork is None or place is None or fork > place:
            problems.append(f"part {name} must be begun once and then have its place")
            continue
        inside = reached(statements)
        silent = [index for index in range(len(entries)) if QUIET & set(windows.functions_of(entries[index], info))]
        # The part has these from its own silent run.
        made = reached(set(silent) & set(statements))
        between = reached(set(range(fork, place)) - set(silent))
        earlier = emitted(reached(range(place)))
        for statement in statements:
            if statement in silent:
                continue
            checks = reached([statement])
            for function in sorted(checks):
                if (kinds := heeded_kinds(defs, function)) is None:
                    problems.append(f"part {name}: {function} reads or changes diagnostics of any kind")
                    continue
                if ITS_OWN in kinds:
                    kinds |= emitted(checks)
                if ASKED in kinds:
                    kinds |= {kind for caller in checks if function in info[caller][2] for line in windows.code_lines(defs, caller)
                              if function + "(" in line for kind in windows.KIND_RE.findall(line)}
                if missing := (kinds & earlier) - heeds.get(name, set()):
                    problems.append(f"part {name}: {function} looks at {sorted(missing)}, which forked_part_heeds does not name")
        if inside & lookups:
            problems.append(f"part {name}: {sorted(inside & lookups)[0]} asks for a type row without noting a miss")
        for noted in NOTED_IN_WORKING_FIELDS:
            note = re.compile(r"assignment_types\.(?:\w+\.)*" + noted + r"(?: <-|\.push\()")
            ask = re.compile(r"assignment_types\.(?:\w+\.)*" + noted + r"\b")
            if not any(note.search(line) for function in made for line in windows.code_lines(defs, function)) and any(note.search(line) for function in between for line in windows.code_lines(defs, function)):
                for function in sorted(inside):
                    if any(ask.search(line) for line in windows.code_lines(defs, function)):
                        problems.append(f"part {name}: {function} reads assignment_types.{noted}, which a statement after its fork notes")
        # What the pipeline itself stores between the fork and the place.
        stored = {field for index in range(fork, place) for field in STORED_RE.findall(entries[index][3])} - {"diagnostics"} - WORKING_FIELDS
        for field in sorted((written(between) | stored) - written(made)):
            if found := readers(field, inside):
                problems.append(f"part {name}: {found[0]} reads {field}, which a statement after its fork writes")
        for field in sorted(written(inside - made | reached(set(statements) - set(silent))) - sent_fields(defs, name)):
            if found := readers(field, reached(range(statements[-1] + 1, len(entries))) | outside):
                problems.append(f"part {name} writes {field}, which {found[0]} reads after it")
    return list(dict.fromkeys(problems))


def main(services):
    """Run the check against the compiler's own pipeline; return the problems found."""
    return windows.with_pipeline(services, part_problems)
