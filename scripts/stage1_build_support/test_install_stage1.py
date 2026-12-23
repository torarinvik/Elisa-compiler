#!/usr/bin/env python3
"""Check snapshots preserve immutable seed inputs and failed installs are atomic."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

# The installer and the provenance modules live one folder up, in scripts/.
SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
from stage1_provenance import fingerprint_artifact, seed_configuration_fingerprint, toolchain_content_view

installer = SCRIPTS / "install_stage1.sh"
with tempfile.TemporaryDirectory(prefix="elisa-install-control-") as directory:
    root = Path(directory) / "source"
    prefix = Path(directory) / "installed"
    for name in ["scripts/stage1_build_support", "scripts/host_environment", "src", "elisacore_std", "bin", "build/runtime"]:
        (root / name).mkdir(parents=True, exist_ok=True)
    for name in ("install_stage1.sh", "platform.sh", "host_environment/newest_llvm_config.sh",
                 "stage1_build_support/freeze_seed_inputs.sh", "assert_stage1_fresh.sh"):
        shutil.copy2(SCRIPTS / name, root / "scripts" / name)
    product = root / "bin/elisac-stage1"
    product.write_text("#!/bin/sh\nexit 0\n")
    product.chmod(0o755)
    bootstrap = Path(directory) / "bootstrap"
    bootstrap.write_bytes(b"bootstrap compiler fixture")
    bootstrap_runtime = Path(directory) / "bootstrap-runtime.o"
    bootstrap_runtime.write_bytes(b"bootstrap runtime fixture")
    seed = {
        "bootstrap_compiler": fingerprint_artifact(bootstrap, exact=True),
        "bootstrap_kind": "stage1",
        "bootstrap_runtime_object": fingerprint_artifact(bootstrap_runtime, exact=True),
        "bootstrap_runtime_expected_sha256": fingerprint_artifact(bootstrap_runtime, exact=True)["sha256"],
    }
    receipt = {"seed_configuration": seed, "product_sha256": fingerprint_artifact(product, exact=True)["sha256"],
               "llvm_toolchain": {"llvm_version": "23.1.8"}}
    # The layout of stage1_provenance.py's write_record.
    (root / "bin/elisac-stage1.provenance.json").write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n")
    runtime = root / "build/runtime/elisacore_runtime.o"
    runtime.write_bytes(b"runtime fixture")
    stamp = Path(str(runtime) + ".inputs.sha256")
    stamp.write_text("runtime input and object digest fixture\n")
    env = {**os.environ, "ELISAC_PREFIX": str(prefix)}
    command = ["bash", str(root / "scripts/install_stage1.sh")]
    subprocess.run(command, env=env, check=True, capture_output=True)
    assert (prefix / "elisacore_runtime.o").read_bytes() == runtime.read_bytes()
    assert (prefix / "elisacore_runtime.o.inputs.sha256").read_bytes() == stamp.read_bytes()
    assert (prefix / "stage1/build/runtime/elisacore_runtime.o.inputs.sha256").read_bytes() == stamp.read_bytes()
    installed_receipt = json.loads((prefix / "stage1/bin/elisac-stage1.provenance.json").read_text())
    assert installed_receipt["installed_snapshot"] is True
    assert installed_receipt["product_sha256"] == receipt["product_sha256"]
    # What it runs with may be any patch release of the LLVM it was built with, and is all that
    # is checked, without Python.
    llvm_config = Path(directory) / "llvm-config"
    for version, status in (("23.1.8", 0), ("23.1.9", 0), ("23.2.0", 2), ("24.0.0", 2)):
        llvm_config.write_text(f'#!/bin/sh\ncase "$1" in --version) echo {version} ;; *) echo /nowhere ;; esac\n')
        llvm_config.chmod(0o755)
        check = subprocess.run(["bash", str(prefix / "stage1/scripts/assert_stage1_fresh.sh")], capture_output=True, text=True,
                               env={**env, "LLVM_CONFIG": str(llvm_config), "ELISA_TOOL_PYTHON": "/nowhere/python"})
        assert check.returncode == status and ("needs LLVM 23.1" in check.stderr) == (status == 2), (version, check)
    installed = installed_receipt["seed_configuration"]
    assert Path(installed["bootstrap_compiler"]["path"]).read_bytes() == bootstrap.read_bytes()
    assert Path(installed["bootstrap_runtime_object"]["path"]).read_bytes() == bootstrap_runtime.read_bytes()
    assert not list(prefix.glob(".stage1.incoming.*"))
    previous = {str(path.relative_to(prefix)): path.read_bytes() for path in prefix.rglob('*') if path.is_file()}
    stamp.unlink()
    result = subprocess.run(command, env=env, capture_output=True, text=True)
    assert result.returncode == 2 and "no runtime freshness stamp" in result.stderr, result
    assert {str(p.relative_to(prefix)): p.read_bytes() for p in prefix.rglob('*') if p.is_file()} == previous
    stamp.write_text("runtime input and object digest fixture\n")
    original_product = product.read_bytes()
    product.write_bytes(b"tampered source product")
    result = subprocess.run(command, env=env, capture_output=True, text=True)
    assert result.returncode == 2 and "product binary does not match" in result.stderr, result
    assert {str(p.relative_to(prefix)): p.read_bytes() for p in prefix.rglob('*') if p.is_file()} == previous
    assert not list(prefix.glob(".stage1.incoming.*"))
    product.write_bytes(original_product)
    # Replacing/removing development inputs cannot invalidate the frozen installed receipt.
    bootstrap.write_bytes(b"new development compiler")
    bootstrap_runtime.unlink()
    producer_variables = ("ELISA_STAGE1_SEED_BOOTSTRAP_BIN", "ELISA_STAGE1_SEED_STAGE0_BIN",
                          "BOOTSTRAP_BIN", "STAGE0_BIN", "ELISACORE_BIN")
    saved = {key: os.environ.pop(key) for key in producer_variables if key in os.environ}
    try:
        current = seed_configuration_fingerprint(installed, exact=True)
    finally:
        os.environ.update(saved)
    assert toolchain_content_view(current) == toolchain_content_view(installed)
    # Installing from an outdated receipt must fail before touching the previous snapshot.
    result = subprocess.run(command, env=env, capture_output=True, text=True)
    assert result.returncode == 2 and "bootstrap_compiler changed" in result.stderr, result
    assert {str(p.relative_to(prefix)): p.read_bytes() for p in prefix.rglob('*') if p.is_file()} == previous
    assert not list(prefix.glob(".stage1.incoming.*"))
    frozen = Path(installed["bootstrap_compiler"]["path"])
    frozen.write_bytes(b"tampered installed compiler")
    saved = {key: os.environ.pop(key) for key in producer_variables if key in os.environ}
    try:
        assert toolchain_content_view(seed_configuration_fingerprint(installed, exact=True)) != toolchain_content_view(installed)
    finally:
        os.environ.update(saved)
with tempfile.TemporaryDirectory(prefix="elisa bootstrap discovery ") as directory:
    root = Path(directory)
    source = root / "Elisa Projects" / "Elisa-compiler"
    source.mkdir(parents=True)
    bootstrap = root / "Go projects" / "Elisa-core" / "compiler" / "bin" / "elisac"
    bootstrap.parent.mkdir(parents=True)
    bootstrap.write_text("not a compiler\n")
    bootstrap.chmod(0o755)
    snapshot = root / "installed snapshot"
    snapshot.mkdir()
    shutil.copytree(installer.parent, snapshot / "scripts", symlinks=True)
    (snapshot / "SNAPSHOT").write_text(f"from:     {source}\n")
    env = os.environ.copy()
    for key in ("ELISACORE_BIN", "ELISA_CORE", "ELISA_STAGE1_SEED_BOOTSTRAP_KIND", "ELISA_STAGE1_BIN"):
        env.pop(key, None)
    result = subprocess.run(["bash", str(snapshot / "scripts/elisac_stage1.sh"), "--seed"],
                            env=env, capture_output=True, text=True)
    # The fixture is deliberately not a compiler; bootstrap identification must
    # fail on the discovered path before starting an expensive seed build.
    assert result.returncode == 2 and str(bootstrap) in result.stderr, result
print("Stage1 installation control passed: immutable seed inputs, tamper detection, atomic failure, runtime stamp, snapshot bootstrap discovery")
