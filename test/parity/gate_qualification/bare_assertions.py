#!/usr/bin/env python3
"""Finds lines of shell scripts that look like assertions and cannot fail.

    bare_assertions.py PATH...    each a script or a folder; exits with 1 when it finds any

Two kinds of statement state what must hold and have no effect when it does not, even under
`set -e`: a `[[ ]]` or `(( ))` that stands alone, which bash 3.2 passes over, and a command
whose result `!` inverts, which every bash passes over. Statements whose status something
uses are left out: the last one of a function, a script or a condition.

It reads statements, not the whole grammar: quotes, continued lines and here-documents are
followed, scripts inside strings are not looked into.
"""
import re
import sys
from pathlib import Path

HERE_DOCUMENT = re.compile(r"(?<!<)<<(?!<)(-?)\s*(['\"]?)(\w+)\2")
# What may stand in front of a statement on its line: a keyword, a brace, the pattern of a case
# or the head of a function.
LEADING = re.compile(r"(?:(?:then|do|else|\{)\s+|[\w./-]+\(\)\s*\{\s+|\(?[^\s()'\"$]+(?:\s*\|\s*[^\s()'\"$]+)*\)\s+)")
# The statement before one of these hands on its status.
STATUS_USED = re.compile(r"(?:\}|then\b|do\b|\)|return\s*(?:$|\$\?)|\w+=\$\?|local \w+=\$\?|exit\s*(?:$|\$\?))")


def logical_lines(text: str):
    """The lines outside here-documents, continued ones joined, each with its first number."""
    lines, number, delimiters = text.split("\n"), 0, []
    while number < len(lines):
        first, joined = number, lines[number]
        number += 1
        while number < len(lines) and re.search(r"(?:\\|\|\||&&|(?<!\|)\|)$", joined.rstrip()) and not joined.lstrip().startswith("#"):
            joined = re.sub(r"\\$", "", joined.rstrip()) + " " + lines[number].strip()
            number += 1
        delimiters = [(match[3], match[1]) for match in HERE_DOCUMENT.finditer(joined)]
        for word, dash in delimiters:
            while number < len(lines) and (lines[number].lstrip("\t") if dash else lines[number]) != word:
                number += 1
            number += 1
        yield first + 1, joined.strip()


def statements(line: str):
    """Splits a line at the semicolons outside quotes and brackets; drops a comment."""
    start, depth, quote, position = 0, 0, "", 0
    while position < len(line):
        character = line[position]
        if quote:
            if character == "\\" and quote == '"':
                position += 1
            elif character == quote:
                quote = ""
        elif character == "\\":
            position += 1
        elif character in "'\"":
            quote = character
        elif character in "([":
            depth += 1
        elif character in ")]":
            depth = max(depth - 1, 0)
        elif character == "#" and depth == 0 and (position == 0 or line[position - 1].isspace()):
            line = line[:position]
            break
        elif character == ";" and depth == 0:
            yield line[start:position].strip()
            if line[position:position + 2] == ";;":
                yield ";;"
                position += 1
            start = position + 1
        position += 1
    yield line[start:].strip()


def cannot_fail(statement: str) -> bool:
    if re.match(r"! \S", statement):
        # In a list the inverted command is a condition of what follows it.
        return not re.search(r"\|\||&&", statement)
    if re.match(r"\[\[ .*\]\]$", statement):
        return True
    # An arithmetic statement that assigns is there for its effect.
    return bool(re.match(r"\(\( .*\)\)$", statement)) and not re.search(r"\+\+|--|(?<![<>=!])=(?!=)", statement)


def what_follows(found: list[tuple[int, str]], place: int) -> str:
    """The statement that runs after this one, which may be the last of a branch of an if or a case."""
    while place + 1 < len(found):
        following = found[place + 1][1]
        if re.match(r"(?:else|elif)\b|;;", following):
            place = end_of_choice(found, place + 1) - 1
        elif re.match(r"(?:fi|esac)\b", following):
            place += 1
        else:
            return following
    return "}"


def end_of_choice(found: list[tuple[int, str]], place: int) -> int:
    """The place of the `fi` or `esac` that ends the if or the case around this place."""
    depth = 0
    for end in range(place, len(found)):
        if re.match(r"(?:if|case)\s", found[end][1]):
            depth += 1
        elif re.match(r"(?:fi|esac)\b", found[end][1]):
            if depth == 0:
                return end
            depth -= 1
    return len(found)


def bare_assertions(text: str):
    found = [(number, part) for number, line in logical_lines(text) for part in statements(line) if part]
    for place, (number, statement) in enumerate(found):
        while (leading := LEADING.match(statement)) and not statement.startswith(("[[", "((", "! ")):
            statement = statement[leading.end():]
        if cannot_fail(statement) and not STATUS_USED.match(what_follows(found, place)):
            yield number, statement


def main(arguments: list[str]) -> int:
    scripts = [script for argument in map(Path, arguments)
               for script in (sorted(argument.rglob("*.sh")) if argument.is_dir() else [argument])]
    count = 0
    for script in scripts:
        for number, statement in bare_assertions(script.read_text(errors="replace")):
            count += 1
            print(f"{script}:{number}: {statement}")
    print(f"{count} lines that cannot fail in {len(scripts)} scripts", file=sys.stderr)
    return 1 if count or not scripts else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
