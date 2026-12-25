#!/usr/bin/env python3
"""The processor a product is built for, and what the product says on a machine that lacks it."""
from __future__ import annotations

import os
from pathlib import Path
import platform
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SHELL = """
set -euo pipefail
. "$1/scripts/platform.sh"
. "$1/scripts/stage1_build_support/elisac_stage1_seed_link.sh"
ELISA_CLANG_TOOL="${ELISA_CLANG:-$(command -v clang)}"
"""


def shell(script: str, **settings: str) -> subprocess.CompletedProcess[str]:
    environment = {name: value for name, value in os.environ.items() if name != "ELISACORE_TARGET_CPU"}
    return subprocess.run(["bash", "-c", SHELL + script, "bash", str(ROOT)], env={**environment, **settings},
                          capture_output=True, text=True, check=False)


class ProductProcessorTests(unittest.TestCase):
    def processor(self, system: str, machine: str, request: str = "") -> str:
        result = shell(f"ELISA_HOST_OS={system} ELISA_HOST_ARCH={machine}\nelisa_product_processor",
                       ELISACORE_TARGET_CPU=request)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def test_linux_has_a_fixed_one(self) -> None:
        self.assertEqual(self.processor("Linux", "x86_64"), "x86-64-v2")
        self.assertEqual(self.processor("Linux", "aarch64"), "generic")

    def test_a_request_goes_first(self) -> None:
        self.assertEqual(self.processor("Linux", "x86_64", "znver3"), "znver3")
        for request in ("native", "Native", "HOST"):
            self.assertEqual(self.processor("Linux", "x86_64", request), "native")

    def test_the_name_of_this_machine_is_recorded(self) -> None:
        result = shell("seed_processor_name", ELISACORE_TARGET_CPU="native")
        self.assertRegex(result.stdout, r"^native \(\S+\)\n$", result.stderr)


@unittest.skipUnless(platform.system() == "Linux" and platform.machine() == "x86_64", "only x86-64 Linux has the check")
class ProcessorCheckTests(unittest.TestCase):
    def run_product(self, processor: str) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as folder:
            build = shell(f"""
seed_write_processor_check {processor} >"{folder}/check.c"
echo 'int main(void) {{ return 7; }}' >"{folder}/main.c"
"$ELISA_CLANG_TOOL" -Wl,--gc-sections -o "{folder}/product" "{folder}/main.c" "{folder}/check.c"
""")
            self.assertEqual(build.returncode, 0, build.stderr)
            return subprocess.run([f"{folder}/product"], capture_output=True, text=True, check=False)

    def test_it_is_silent_where_the_product_runs(self) -> None:
        for processor in ("x86-64", "x86-64-v2", "native"):
            result = self.run_product(processor)
            self.assertEqual((result.returncode, result.stderr), (7, ""), processor)

    def test_it_says_what_is_missing(self) -> None:
        # No processor of one maker does what these two do together.
        refused = [result for result in map(self.run_product, ("sapphirerapids", "znver1")) if result.returncode != 7]
        self.assertTrue(refused)
        for result in refused:
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertRegex(result.stderr, r"^error: this compiler was built for the processor \w+, and this machine's has no \S+;.*\n$")

    def test_an_unknown_processor_stops_the_seed(self) -> None:
        result = shell("seed_write_processor_check no-such-processor")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('clang does not know the processor "no-such-processor"', result.stderr)


if __name__ == "__main__":
    unittest.main()
