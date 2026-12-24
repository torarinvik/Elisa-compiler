"""A Stage0 build that stands still at its own checkpoint is run to the end (stage0_progress.sh)."""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RESUMABLE = ROOT / "test" / "parity" / "shared" / "stage0_resumable.sh"

# Stands for Stage0: the run NUMBER reaches the declarations that LINE names for it, and stops there
# unless it is told to go on or has reached the end.
STAGE0 = """
echo run >> "$1/runs"
reached=$(sed -n "$(wc -l < "$1/runs" | tr -d ' ')p" "$1/reached")
[[ "${ELISACORE_ANALYSIS_BOOTSTRAP-}" == 0 ]] && { echo "to the end" >> "$1/runs"; exit 0; }
[[ "$reached" == end ]] && exit 0
echo "build incomplete: initial analysis checkpoint saved ($reached final-check phases); rerun the same build to continue" >&2
exit 75
"""


class StageZeroProgressTests(unittest.TestCase):
    def runs(self, reached: list[str]) -> list[str]:
        with tempfile.TemporaryDirectory() as directory:
            Path(directory, "stage0.sh").write_text(STAGE0, encoding="utf-8")
            Path(directory, "reached").write_text("".join(line + "\n" for line in reached), encoding="utf-8")
            result = subprocess.run(
                ["bash", "-c", 'set -euo pipefail; unset ELISACORE_ANALYSIS_BOOTSTRAP; source "$1"; stage0_until_complete bash "$2/stage0.sh" "$2"',
                 "test", str(RESUMABLE), directory], capture_output=True, text=True, check=False, timeout=20)
            self.assertEqual(result.returncode, 0, result.stderr)
            return Path(directory, "runs").read_text(encoding="utf-8").splitlines()

    def test_a_build_that_gets_further_is_resumed_as_often_as_it_stops(self) -> None:
        self.assertEqual(self.runs(["10/90 declarations, 0/11", "90/90 declarations, 0/11", "90/90 declarations, 3/11", "end"]), ["run"] * 4)

    def test_a_build_that_stands_still_runs_to_the_end(self) -> None:
        self.assertEqual(self.runs(["10/90 declarations, 0/11", "90/90 declarations, 0/11", "90/90 declarations, 0/11"]), ["run"] * 4 + ["to the end"])

    def test_a_build_that_falls_back_runs_to_the_end(self) -> None:
        self.assertEqual(self.runs(["50/90 declarations, 0/11", "9/90 declarations, 0/11"]), ["run"] * 3 + ["to the end"])


if __name__ == "__main__":
    unittest.main()
