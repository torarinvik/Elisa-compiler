#!/usr/bin/env python3
"""The wall-clock deadline of a Stage1 seed: five seconds after edits, an hour from cold caches.

A seed after edits reuses what the last seed of this tree left behind: the proven SMT
obligations, kept per bootstrap compiler, and the optimized object partitions, kept per LLVM
release and optimization level. A seed starts from cold caches when this tree has no earlier
seed, when ELISACORE_ANALYSIS_BOOTSTRAP turns off the checkpoints that a longer seed resumes from,
when the bootstrap compiler is a stage1 product (which keeps none of these caches), when the
bootstrap compiler, LLVM release or optimization level differs from that seed's, or when the SMT
proof cache is gone. Such a seed may take many minutes, so it runs under a
one-hour guard against hangs instead of the five-second limit.

Prints the deadline in seconds, and says on standard error why a seed counts as cold.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

# stage1_artifact_fingerprint.py lives one folder up, in scripts/.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from stage1_artifact_fingerprint import fingerprint_artifact


REBUILD_SECONDS = 5
COLD_BUILD_SECONDS = 3600


def smt_proof_cache():
    """The proof cache a seed uses (elisac_stage1_seed.sh), or None when it is turned off."""
    configured = os.environ.get("ELISACORE_SMT_CACHE_DIR")
    if configured is not None:
        return Path(configured) if configured else None
    return Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "elisac-smt-proofs"


def cold_reason(product, bootstrap, llvm_config):
    """Why a seed starts from cold caches, or None for a seed after edits."""
    try:
        record = json.loads(Path(f"{product}.provenance.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        record = None
    if not isinstance(record, dict):
        return "this tree has no earlier seed"
    # A seed that misses five seconds goes on from the checkpoint that Stage0 saves; any value here turns that off.
    if os.environ.get("ELISACORE_ANALYSIS_BOOTSTRAP"):
        return "the bootstrap compiler saves no checkpoints to resume from"
    # The caches above belong to Stage0; a stage1 bootstrap analyses and optimizes anew.
    if os.environ.get("ELISA_STAGE1_SEED_BOOTSTRAP_KIND") == "stage1":
        return "a stage1 bootstrap keeps no seed caches"
    configuration = record.get("seed_configuration") or {}
    recorded_bootstrap = configuration.get("bootstrap_compiler") or {}
    current_bootstrap = fingerprint_artifact(bootstrap, recorded_bootstrap, description="bootstrap compiler")
    if current_bootstrap["sha256"] != recorded_bootstrap.get("sha256"):
        return "the bootstrap compiler changed since the last seed"
    version = subprocess.run([llvm_config, "--version"], capture_output=True, text=True, check=True).stdout.strip()
    if version != (record.get("llvm_toolchain") or {}).get("llvm_version"):
        return f"LLVM is {version}, not the release of the last seed"
    if configuration.get("optimization_level") != os.environ.get("ELISA_STAGE1_SEED_OPT_LEVEL", "-O3"):
        return "the optimization level changed since the last seed"
    cache = smt_proof_cache()
    return "the SMT proof cache is gone" if cache is not None and not cache.is_dir() else None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("product", help="the Stage1 product the seed writes")
    parser.add_argument("bootstrap", help="the bootstrap compiler the seed runs")
    parser.add_argument("llvm_config", help="llvm-config of the LLVM the seed links against")
    arguments = parser.parse_args(argv)
    try:
        reason = cold_reason(arguments.product, arguments.bootstrap, arguments.llvm_config)
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"stage1_seed_deadline.py: {error}", file=sys.stderr)
        return 2
    if reason:
        print(f"seed: cold caches ({reason}): the one-hour guard applies instead of the five-second limit",
              file=sys.stderr)
    print(COLD_BUILD_SECONDS if reason else REBUILD_SECONDS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
