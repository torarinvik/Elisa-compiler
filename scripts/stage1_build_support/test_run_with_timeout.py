#!/usr/bin/env python3
"""Exercise the seed wall-time runner and its deadline without invoking either compiler stage."""
from __future__ import annotations

import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import Mock, patch

# run_with_timeout.py lives one folder up, in scripts/.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import run_with_timeout
import stage1_seed_deadline


ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / "scripts" / "run_with_timeout.py"


class RunWithTimeoutTests(unittest.TestCase):
    def test_deadline_race_with_exited_group(self) -> None:
        process = Mock(pid=123)
        process.wait.return_value = 75
        process.poll.return_value = 75
        with (
            patch.object(run_with_timeout.subprocess, "Popen", return_value=process),
            patch.object(run_with_timeout.signal, "signal"),
            patch.object(run_with_timeout, "_wait_for_exit", side_effect=subprocess.TimeoutExpired(["compiler"], 5)),
            patch.object(run_with_timeout, "_kill_descendants"),
            patch.object(run_with_timeout.os, "killpg", side_effect=[None, PermissionError(), ProcessLookupError()]),
        ):
            self.assertEqual(run_with_timeout.run(["compiler"], 5), 124)
        process.kill.assert_called_once()

    def test_deadline_reports_permission_denied_for_live_child(self) -> None:
        process = Mock(pid=123)
        process.wait.side_effect = subprocess.TimeoutExpired(["compiler"], 5)
        process.poll.return_value = None
        with (
            patch.object(run_with_timeout.subprocess, "Popen", return_value=process),
            patch.object(run_with_timeout.signal, "signal"),
            patch.object(run_with_timeout, "_wait_for_exit", side_effect=subprocess.TimeoutExpired(["compiler"], 5)),
            patch.object(run_with_timeout, "_kill_descendants"),
            patch.object(run_with_timeout.os, "killpg", side_effect=PermissionError()),
        ):
            self.assertEqual(run_with_timeout.run(["compiler"], 5), 125)
        process.kill.assert_called_once()
        process.wait.assert_called_once_with(timeout=0.05)

    def test_timeout_terminates_owned_process_group(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            marker = Path(temporary) / "child-finished"
            child = (
                "import pathlib,sys,time; time.sleep(0.6); "
                "pathlib.Path(sys.argv[1]).write_text('alive')"
            )
            parent = (
                "import subprocess,sys,time; "
                "subprocess.Popen([sys.executable,'-c',sys.argv[1],sys.argv[2]]); "
                "time.sleep(10)"
            )
            result = subprocess.run(
                [
                    sys.executable,
                    str(RUNNER),
                    "0.1",
                    "--",
                    sys.executable,
                    "-c",
                    parent,
                    child,
                    str(marker),
                ],
                capture_output=True,
                text=True,
                check=False,
                timeout=5,
            )
            self.assertEqual(result.returncode, 124, result.stderr)
            self.assertIn("deadline exceeded (0.1s)", result.stderr)
            time.sleep(0.7)
            self.assertFalse(marker.exists(), "a descendant survived the process-group timeout")

    def test_timeout_reaches_a_descendant_in_a_session_of_its_own(self) -> None:
        # As a rebuild starts its seed: under a second runner, which has a session of its own.
        with tempfile.TemporaryDirectory() as temporary:
            marker = Path(temporary) / "child-finished"
            child = "import pathlib,sys,time; time.sleep(1.5); pathlib.Path(sys.argv[1]).write_text('alive')"
            result = subprocess.run(
                [sys.executable, str(RUNNER), "0.7", "--", sys.executable, str(RUNNER), "10", "--", sys.executable, "-c", child, str(marker)],
                capture_output=True, text=True, check=False, timeout=5,
            )
            self.assertEqual(result.returncode, 124, result.stderr)
            time.sleep(1.6)
            self.assertFalse(marker.exists(), "a descendant in another session survived the timeout")

    def test_parent_signal_terminates_nested_process_group(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            marker = Path(temporary) / "nested-child-finished"
            child = (
                "import pathlib,sys,time; time.sleep(0.6); "
                "pathlib.Path(sys.argv[1]).write_text('alive')"
            )
            parent = (
                "import subprocess,sys,time; "
                "subprocess.Popen([sys.executable,'-c',sys.argv[1],sys.argv[2]]); "
                "time.sleep(10)"
            )
            wrapper = subprocess.Popen(
                [
                    sys.executable,
                    str(RUNNER),
                    "10",
                    "--",
                    sys.executable,
                    "-c",
                    parent,
                    child,
                    str(marker),
                ],
                start_new_session=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            time.sleep(0.1)
            os.killpg(wrapper.pid, signal.SIGTERM)
            stdout, stderr = wrapper.communicate(timeout=5)
            self.assertEqual(wrapper.returncode, 128 + signal.SIGTERM, stderr or stdout)
            time.sleep(0.7)
            self.assertFalse(marker.exists(), "a nested descendant survived the parent signal")

    def test_signal_exit_status_is_preserved(self) -> None:
        result = subprocess.run(
            [sys.executable, str(RUNNER), "2", "--", sys.executable, "-c", "raise SystemExit(23)"],
            capture_output=True,
            text=True,
            check=False,
            timeout=5,
        )
        self.assertEqual(result.returncode, 23, result.stderr)

    def test_a_slow_command_is_announced_and_goes_on(self) -> None:
        def run(seconds: str) -> tuple[int, str]:
            result = subprocess.run(
                [sys.executable, str(RUNNER), "--say-after", "0.5", "still running", "20", "--",
                 sys.executable, "-c", f"import time; time.sleep({seconds}); raise SystemExit(23)"],
                capture_output=True, text=True, check=False, timeout=30,
            )
            return result.returncode, result.stderr

        self.assertEqual(run("2"), (23, "still running\n"))
        self.assertEqual(run("0"), (23, ""))

    def test_missing_command_is_distinct(self) -> None:
        result = subprocess.run(
            [sys.executable, str(RUNNER), "2", "--", str(Path(tempfile.gettempdir()) / "not-a-command")],
            capture_output=True,
            text=True,
            check=False,
            timeout=5,
        )
        self.assertEqual(result.returncode, 127, result.stderr)

    def test_stage1_seed_entrypoint_takes_the_deadline_of_its_caches(self) -> None:
        entrypoint = (ROOT / "scripts" / "elisac_stage1.sh").read_text(encoding="utf-8")
        self.assertIn('"$ROOT/scripts/stage1_build_support/stage1_seed_deadline.py" "$BIN" "$BOOTSTRAP_BIN" "$LLVM_CONFIG"', entrypoint)
        self.assertIn('seed_until_complete 3600 "$seed_expected" "$@"', entrypoint)
        self.assertIn('ELISA_STAGE1_SEED_TIMEOUT_WRAPPED:-0', entrypoint)


class StageOneSeedDeadlineTests(unittest.TestCase):
    """A seed after edits should take five seconds; a seed from cold caches may take the hour."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.work = Path(directory.name)
        self.bootstrap = self.work / "elisac"
        self.bootstrap.write_text("stage0")
        self.llvm_config = self.work / "llvm-config"
        self.llvm_config.write_text("#!/bin/sh\necho 23.1.7\n")
        self.llvm_config.chmod(0o755)
        self.product = self.work / "elisac-stage1"
        proofs = self.work / "proofs"
        proofs.mkdir()
        environment = patch.dict(os.environ, {"ELISACORE_SMT_CACHE_DIR": str(proofs)})
        environment.start()
        self.addCleanup(environment.stop)
        os.environ.pop("ELISA_STAGE1_SEED_OPT_LEVEL", None)
        os.environ.pop("ELISA_STAGE1_SEED_BOOTSTRAP_KIND", None)
        os.environ.pop("ELISACORE_ANALYSIS_BOOTSTRAP", None)

    def record_seed(self, llvm_version: str = "23.1.7") -> None:
        bootstrap = stage1_seed_deadline.fingerprint_artifact(self.bootstrap)
        record = {"seed_configuration": {"bootstrap_compiler": bootstrap, "optimization_level": "-O3"},
                  "llvm_toolchain": {"llvm_version": llvm_version}}
        Path(f"{self.product}.provenance.json").write_text(json.dumps(record))

    def cold_reason(self) -> str | None:
        return stage1_seed_deadline.cold_reason(self.product, self.bootstrap, str(self.llvm_config))

    def test_a_seed_after_edits_is_warm(self) -> None:
        self.record_seed()
        self.assertIsNone(self.cold_reason())

    def test_a_tree_without_an_earlier_seed_is_cold(self) -> None:
        self.assertEqual(self.cold_reason(), "this tree has no earlier seed")

    def test_a_new_bootstrap_compiler_is_cold(self) -> None:
        self.record_seed()
        self.bootstrap.write_text("rebuilt stage0")
        self.assertEqual(self.cold_reason(), "the bootstrap compiler changed since the last seed")

    def test_a_new_llvm_release_is_cold(self) -> None:
        self.record_seed(llvm_version="23.1.6")
        self.assertEqual(self.cold_reason(), "LLVM is 23.1.7, not the release of the last seed")

    def test_another_optimization_level_is_cold(self) -> None:
        self.record_seed()
        os.environ["ELISA_STAGE1_SEED_OPT_LEVEL"] = "-O1"
        self.assertEqual(self.cold_reason(), "the optimization level changed since the last seed")

    def test_a_stage1_bootstrap_is_cold(self) -> None:
        self.record_seed()
        os.environ["ELISA_STAGE1_SEED_BOOTSTRAP_KIND"] = "stage1"
        self.assertEqual(self.cold_reason(), "a stage1 bootstrap keeps no seed caches")

    def test_a_seed_without_checkpoints_is_warm(self) -> None:
        self.record_seed()
        os.environ["ELISACORE_ANALYSIS_BOOTSTRAP"] = "0"
        self.assertIsNone(self.cold_reason())

    def test_a_lost_proof_cache_is_cold(self) -> None:
        self.record_seed()
        os.environ["ELISACORE_SMT_CACHE_DIR"] = str(self.work / "gone")
        self.assertEqual(self.cold_reason(), "the SMT proof cache is gone")

    def test_the_script_prints_the_deadline(self) -> None:
        arguments = [sys.executable, str(ROOT / "scripts" / "stage1_build_support" / "stage1_seed_deadline.py"),
                     str(self.product), str(self.bootstrap), str(self.llvm_config)]
        cold = subprocess.run(arguments, capture_output=True, text=True, check=False, timeout=10)
        self.record_seed()
        warm = subprocess.run(arguments, capture_output=True, text=True, check=False, timeout=10)
        self.assertEqual((cold.returncode, cold.stdout, warm.returncode, warm.stdout), (0, "3600\n", 0, "5\n"))
        self.assertIn("seed: cold caches (this tree has no earlier seed)", cold.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
