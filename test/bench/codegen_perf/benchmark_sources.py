#!/usr/bin/env python3
"""Find the source files of the code-generation benchmarks.

A benchmark NAME has an Elisa source NAME.elisa and companions with the same name: NAME.c,
and for the cross-language set NAME.rs and NAME.zig. The checked kernels, which pair an
Elisa kernel with a C checker (NAME_check.c), sit at the top of this folder. Every other
benchmark sits in one topic folder below programs/, for example
programs/dynamic_arrays/darray_sum.elisa. Benchmark names are unique across the folders.

usage: benchmark_sources.py BENCHMARK_FOLDER         prints every benchmark name, sorted
       benchmark_sources.py BENCHMARK_FOLDER NAME    prints NAME's sources without a suffix
"""
import sys
from pathlib import Path


def benchmark_sources(benchmark_folder: Path) -> list[Path]:
    """Every benchmark's Elisa source: the checked kernels, then the programs by topic."""
    folder = Path(benchmark_folder)
    return sorted(folder.glob("*.elisa")) + sorted(folder.glob("programs/*/*.elisa"))


def benchmark_names(benchmark_folder: Path) -> list[str]:
    return sorted(source.stem for source in benchmark_sources(benchmark_folder))


def benchmark_stem(benchmark_folder: Path, name: str) -> Path:
    """NAME's sources without a suffix: add .elisa, .c, .rs or .zig to name one of them."""
    matches = [source for source in benchmark_sources(benchmark_folder) if source.stem == name]
    if len(matches) != 1:
        raise LookupError(f"expected one benchmark source {name}.elisa in {benchmark_folder}, found {len(matches)}")
    return matches[0].with_suffix("")


def main(arguments: list[str]) -> int:
    if len(arguments) == 1:
        print("\n".join(benchmark_names(Path(arguments[0]))))
        return 0
    if len(arguments) == 2:
        try:
            print(benchmark_stem(Path(arguments[0]), arguments[1]))
        except LookupError as error:
            print(error, file=sys.stderr)
            return 2
        return 0
    print("usage: benchmark_sources.py BENCHMARK_FOLDER [NAME]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
