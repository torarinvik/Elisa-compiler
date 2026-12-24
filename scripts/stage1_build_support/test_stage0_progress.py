"""Builds that Stage0 stops at its own checkpoints are run to their end (stage0_progress.sh)."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PROGRESS = ROOT / "scripts" / "stage1_build_support" / "stage0_progress.sh"
RUNNER = ROOT / "scripts" / "run_with_timeout.py"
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

# Stands for a seed: the run NUMBER works for the seconds, leaves the progress and ends with the status
# that LINE names for it.
SEED = """
echo "run bootstrap=${ELISACORE_ANALYSIS_BOOTSTRAP-}" >> "$1/runs"
read -r seconds status progress <<< "$(sed -n "$(wc -l < "$1/runs" | tr -d ' ')p" "$1/plan")"
sleep "$seconds"
echo "$progress" > "$ELISA_STAGE1_SEED_PROGRESS"
exit "$status"
"""


class SeedUntilCompleteTests(unittest.TestCase):
    def seed(self, plan: list[str], guard: int = 60, expected: int = 1) -> tuple[int, list[str], str]:
        with tempfile.TemporaryDirectory() as directory:
            Path(directory, "seed.sh").write_text(SEED, encoding="utf-8")
            Path(directory, "plan").write_text("".join(line + "\n" for line in plan), encoding="utf-8")
            script = f"""set -euo pipefail; unset ELISACORE_ANALYSIS_BOOTSTRAP; source "{PROGRESS}"
export ELISA_STAGE1_SEED_PROGRESS="$1/progress"
seed_within() {{ "{sys.executable}" "{RUNNER}" --say-after "$2" slow "$1" -- bash "$3/seed.sh" "$3"; }}
seed_until_complete {guard} {expected} "$1" """
            result = subprocess.run(["bash", "-c", script, "test", directory], capture_output=True, text=True, check=False, timeout=90)
            return result.returncode, Path(directory, "runs").read_text(encoding="utf-8").splitlines(), result.stderr

    def test_a_seed_that_misses_the_expected_time_says_so_and_goes_on(self) -> None:
        self.assertEqual(self.seed(["3 0"]), (0, ["run bootstrap="], "slow\n"))

    def test_a_quick_seed_says_nothing(self) -> None:
        self.assertEqual(self.seed(["0 0"], expected=30), (0, ["run bootstrap="], ""))

    def test_a_seed_goes_on_from_each_checkpoint_and_is_called_slow_once(self) -> None:
        status, runs, messages = self.seed(["3 75 10 0", "3 75 90 0", "0 0"])
        self.assertEqual((status, runs, messages.count("slow")), (0, ["run bootstrap="] * 3, 1))

    def test_a_seed_that_stands_still_runs_to_the_end(self) -> None:
        status, runs, _ = self.seed(["0 75 10 0", "0 75 10 0", "0 0"])
        self.assertEqual((status, runs), (0, ["run bootstrap="] * 2 + ["run bootstrap=0"]))

    def test_a_failure_is_returned_unchanged(self) -> None:
        self.assertEqual(self.seed(["0 3"], expected=30), (3, ["run bootstrap="], ""))

    def test_only_the_guard_stops_a_seed(self) -> None:
        status, runs, messages = self.seed(["60 0"], guard=3)
        self.assertEqual((status, runs), (124, ["run bootstrap="]))
        self.assertIn("deadline exceeded", messages)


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
