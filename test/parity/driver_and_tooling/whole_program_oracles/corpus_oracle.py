#!/usr/bin/env python3
"""The differential corpus's table of recorded Stage0 answers.

    corpus_oracle.py plan   ROOT STAGE0_TREE TABLE MODE WORK
    corpus_oracle.py settle ROOT STAGE0_TREE TABLE MODE WORK

The table has one `PROGRAM<TAB>ANSWER` row per recorded program. PROGRAM is a path under
ROOT, or `stage0:` and a path under the Stage0 tree. ANSWER is `refused` (Stage0 does not
build a runnable program) or the exit code of the program Stage0 builds; an exit code is
recorded only for a program that includes the compiler's own sources.

`plan` reads WORK/all_programs.txt and writes
    WORK/selected.txt   the programs to run: all of them for `audit` and `record`, and for
                        `check` those not recorded as refused
    WORK/recorded.tsv   `PROGRAM<TAB>EXIT CODE` for the recorded exit codes, by absolute path
It fails when a row names a program that is no longer in the corpus.

`settle` reads the `ANSWER` rows of WORK/results.txt, which `audit` and `record` produce.
`audit` fails when Stage0's answers differ from the table; `record` writes the table.
"""
import os
import re
import sys

INCLUDE = re.compile(r'^include\s+"([^"]+)"', re.MULTILINE)
HEADER = """# Recorded Stage0 answers for the differential corpus: PROGRAM<TAB>ANSWER.
# Written by differential_corpus.sh --record; see that script for what the answers mean.
"""


class Corpus:
    def __init__(self, root, stage0_tree, table):
        self.root = os.path.realpath(root)
        self.stage0_tree = os.path.realpath(stage0_tree)
        self.table = table
        self.sources = os.path.join(self.root, "src") + os.sep
        self.includes_compiler = {}

    def key(self, path):
        path = os.path.realpath(path)
        if path.startswith(self.root + os.sep):
            return os.path.relpath(path, self.root)
        return "stage0:" + os.path.relpath(path, self.stage0_tree)

    def read_table(self):
        rows = {}
        if os.path.exists(self.table):
            for line in open(self.table, encoding="utf-8"):
                if line.strip() and not line.startswith("#"):
                    program, answer = line.rstrip("\n").split("\t")
                    rows[program] = answer
        return rows

    def includes_compiler_sources(self, path, visiting=()):
        """Does PATH include, directly or through its includes, a file under ROOT/src?"""
        path = os.path.realpath(path)
        if path.startswith(self.sources):
            return True
        if path in self.includes_compiler:
            return self.includes_compiler[path]
        found = False
        if path not in visiting:
            try:
                text = open(path, encoding="utf-8", errors="replace").read()
            except OSError:
                text = ""
            folder = os.path.dirname(path)
            found = any(
                self.includes_compiler_sources(os.path.join(folder, name), visiting + (path,))
                for name in INCLUDE.findall(text)
            )
        self.includes_compiler[path] = found
        return found


def plan(corpus, mode, work):
    programs = [line.rstrip("\n") for line in open(os.path.join(work, "all_programs.txt"), encoding="utf-8")]
    rows = corpus.read_table()
    keys = {corpus.key(path): path for path in programs}
    gone = sorted(set(rows) - set(keys))
    selected, recorded = [], []
    for key, path in keys.items():
        answer = rows.get(key)
        if mode == "check" and answer == "refused":
            continue
        selected.append(path)
        if mode == "check" and answer is not None:
            recorded.append(f"{path}\t{answer}\n")
    open(os.path.join(work, "selected.txt"), "w", encoding="utf-8").write("".join(p + "\n" for p in sorted(selected)))
    open(os.path.join(work, "recorded.tsv"), "w", encoding="utf-8").write("".join(recorded))
    if gone and mode != "record":
        print(f"differential corpus FAILED: {len(gone)} recorded program(s) are no longer in the corpus;"
              f" remove their rows from {corpus.table}:", file=sys.stderr)
        print("".join(f"  {key}\n" for key in gone), end="", file=sys.stderr)
        return 1
    return 0


def settle(corpus, mode, work):
    answers = {}
    for line in open(os.path.join(work, "results.txt"), encoding="utf-8"):
        fields = line.rstrip("\n").split("\t")
        if fields[0] == "ANSWER":
            path, answer = fields[3], fields[2]
            if answer == "refused" or corpus.includes_compiler_sources(path):
                answers[corpus.key(path)] = answer
    if mode == "record":
        with open(corpus.table, "w", encoding="utf-8") as table:
            table.write(HEADER)
            table.write("".join(f"{key}\t{answers[key]}\n" for key in sorted(answers)))
        print(f"differential corpus: recorded {len(answers)} answers in {corpus.table}", file=sys.stderr)
        return 0
    rows = corpus.read_table()
    differing = sorted(key for key in set(rows) | set(answers) if rows.get(key) != answers.get(key))
    for key in differing:
        print(f"  {key}: recorded {rows.get(key, 'nothing')}, Stage0 answers {answers.get(key, 'nothing to record')}",
              file=sys.stderr)
    if differing:
        print(f"differential corpus audit FAILED: {len(differing)} recorded answer(s) no longer hold"
              " (repair the program, or accept with --record)", file=sys.stderr)
        return 1
    print(f"differential corpus audit: all {len(rows)} recorded answers hold", file=sys.stderr)
    return 0


def main():
    command, root, stage0_tree, table, mode, work = sys.argv[1:7]
    corpus = Corpus(root, stage0_tree, table)
    return {"plan": plan, "settle": settle}[command](corpus, mode, work)


if __name__ == "__main__":
    sys.exit(main())
