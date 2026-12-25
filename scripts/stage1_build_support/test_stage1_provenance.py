"""Stage1 product provenance must notice source, build-recipe, and binary changes."""
import contextlib
import hashlib
import io
import itertools
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest.mock import patch

# The provenance modules live one folder up, in scripts/.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import stage1_provenance
import stage1_artifact_fingerprint
import stage1_toolchain_fingerprint


# Record linked files once per source path. Never descend into linked directories
# or use a linked file in the newest-source check.
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    source = root / "src"
    source.mkdir()
    unit = source / "main.elisa"
    unit.write_text("unit")
    target = root / "outside.elisa"
    target.write_text("outside")
    os.utime(unit, (1, 1))
    (source / "link.elisa").symlink_to(target)
    (source / "cycle").symlink_to(source, target_is_directory=True)
    (source / "missing").symlink_to(root / "missing")
    inventory = stage1_artifact_fingerprint.file_inventory(root, [source, unit])
    assert [name for name, _ in inventory] == ["src/link.elisa", "src/main.elisa"]
    assert stage1_artifact_fingerprint.stat_inventory_digest(inventory, {".elisa"})[-1] == "src/main.elisa"

# Duplicate search directories preserve first-match lookup, including when the
# inherited environment repeats them. Distinct directory order and repeated
# libraries remain significant and must not be erased from provenance.
for count in range(5):
    for directories in itertools.product(("-L/first", "-L/second", "-L/third"), repeat=count):
        normalized = stage1_provenance.normalize_linker_probe_argv(
            ["ld", *directories, "-lvalue", "-lvalue"]
        )
        assert normalized[0] == "ld" and normalized[-2:] == ["-lvalue", "-lvalue"]
        assert len(normalized[1:-2]) == len(set(directories))
        for present in itertools.product((False, True), repeat=3):
            available = {name for name, exists in zip(("-L/first", "-L/second", "-L/third"), present) if exists}
            assert next((name for name in normalized[1:-2] if name in available), None) == next(
                (name for name in directories if name in available), None
            )
assert stage1_provenance.normalize_linker_probe_argv(["ld", "-L/first", "-L/second"]) != stage1_provenance.normalize_linker_probe_argv(["ld", "-L/second", "-L/first"])

# Directories Clang inherits from LIBRARY_PATH belong to the caller, not the toolchain:
# a compiler built under one LIBRARY_PATH stays current under another.
assert stage1_provenance.normalize_linker_probe_argv(
    ["ld", "-L/llvm/lib", "-L/caller/lib", "-lLLVM"], ["/caller/lib"]
) == stage1_provenance.normalize_linker_probe_argv(["ld", "-L/llvm/lib", "-lLLVM"])
with patch.dict(os.environ, {"LIBRARY_PATH": "/caller/lib::/llvm/lib:/flagged/lib"}):
    assert stage1_toolchain_fingerprint.inherited_library_path("/llvm/lib", "-L/flagged/lib -lLLVM", "") == ["/caller/lib"]


# A Stage1 record names the Stage0 commit behind its seed, whether the seed came
# from Stage0 itself or from a Stage1 that Stage0 seeded.
with tempfile.TemporaryDirectory() as directory:
    stage0, stage1 = Path(directory) / "elisac", Path(directory) / "elisac-stage1"
    revision = {"commit": "0123abc", "matches_sources": True}
    Path(f"{stage0}.provenance.json").write_text(json.dumps({"source_revision": revision}))
    Path(f"{stage1}.provenance.json").write_text(json.dumps({"source_revision": "stage1-commit", "stage0_source_revision": revision}))
    assert stage1_artifact_fingerprint.recorded_stage0_revision(str(stage0)) == revision
    assert stage1_artifact_fingerprint.recorded_stage0_revision(str(stage1)) == revision
    assert stage1_artifact_fingerprint.recorded_stage0_revision(str(Path(directory) / "missing")) is None
    assert stage1_artifact_fingerprint.recorded_stage0_revision(None) is None

# An oracle cache wrapper is not the compiler that produced the Stage1 seed.
with patch.dict(os.environ, {"ELISACORE_BIN": "/tools/s0cache", "ELISA_S0_REAL": "/core/elisac"}, clear=True):
    assert stage1_provenance.selected_seed_bootstrap() == "/core/elisac"
    with patch.dict(os.environ, {"ELISA_STAGE1_SEED_BOOTSTRAP_BIN": "/other/elisac"}):
        assert stage1_provenance.selected_seed_bootstrap() == "/other/elisac"
with patch.dict(os.environ, {"ELISACORE_BIN": "/tools/s0cache"}, clear=True):
    assert stage1_provenance.selected_seed_bootstrap() == "/tools/s0cache"

# The parity gate's Stage0 oracle is not the bootstrap of a product rebuilt by Stage1, so it
# must not make that product stale; explicit seed variables and Stage1 oracles still count.
rebuilt = {"seed_configuration": {"bootstrap_kind": "stage1"}}
with patch.object(stage1_provenance, "bootstrap_compiler_kind", lambda _path: "stage0"):
    with patch.dict(os.environ, {"ELISACORE_BIN": "/core/elisac"}, clear=True):
        assert stage1_provenance.stage0_oracle_is_not_bootstrap(rebuilt)
        assert not stage1_provenance.stage0_oracle_is_not_bootstrap({"seed_configuration": {"bootstrap_kind": "stage0"}})
        assert not stage1_provenance.stage0_oracle_is_not_bootstrap({})
        with patch.dict(os.environ, {"ELISA_STAGE1_SEED_BOOTSTRAP_KIND": "stage1"}):
            assert not stage1_provenance.stage0_oracle_is_not_bootstrap(rebuilt)
        with patch.dict(os.environ, {"ELISA_STAGE1_SEED_BOOTSTRAP_BIN": "/core/elisac"}):
            assert not stage1_provenance.stage0_oracle_is_not_bootstrap(rebuilt)
    with patch.dict(os.environ, {}, clear=True):
        assert not stage1_provenance.stage0_oracle_is_not_bootstrap(rebuilt)
with patch.object(stage1_provenance, "bootstrap_compiler_kind", lambda _path: "stage1"):
    with patch.dict(os.environ, {"ELISACORE_BIN": "/snapshot/elisac-stage1"}, clear=True):
        assert not stage1_provenance.stage0_oracle_is_not_bootstrap(rebuilt)

original_revision = stage1_provenance.source_revision
original_toolchain_fingerprint = stage1_provenance.llvm_toolchain_fingerprint
stage1_provenance.source_revision = lambda _root: "test-revision"
# This unit isolates source/recipe/product freshness from the host toolchain. Production
# Stage1 provenance requires LLVM_CONFIG and records its selected backend separately.
stage1_provenance.llvm_toolchain_fingerprint = lambda _previous=None, exact=False: None

# A volatile probe memoization key must not make a seed look like its real toolchain
# changed; concrete linker identity and artifact content must remain part of the gate.
probe_key_inputs = {
    "llvm_toolchain": {
        "external_linker": {
            "path": "/usr/bin/ld",
            "artifact_sha256": "a" * 64,
            "linker_probe_cache_key": "before",
        }
    },
    "seed_configuration": {"mode": "seed"},
    "source_tree_sha256": "b" * 64,
    "build_recipe_sha256": "c" * 64,
}
probe_key_current = {
    **probe_key_inputs,
    "llvm_toolchain": {
        "external_linker": {
            "path": "/usr/bin/ld",
            "artifact_sha256": "a" * 64,
            "linker_probe_cache_key": "after",
        }
    },
}
with patch.object(stage1_provenance, "input_fingerprint", return_value=probe_key_current):
    assert stage1_provenance.check_inputs(".", probe_key_inputs) == 0
probe_key_current["llvm_toolchain"]["external_linker"]["artifact_sha256"] = "d" * 64
with patch.object(stage1_provenance, "input_fingerprint", return_value=probe_key_current):
    assert stage1_provenance.check_inputs(".", probe_key_inputs) == 2

# Compiler filenames are not stage provenance. Recognize the Go Stage0 build identity,
# accept a hash-matched Stage1 manifest, and reject ambiguous binaries instead of guessing.
with tempfile.TemporaryDirectory() as directory:
    compiler = Path(directory) / "elisac-stage1"
    compiler.write_bytes(b"compiler executable")
    with patch.dict(os.environ, {"ELISA_STAGE1_SEED_BOOTSTRAP_KIND": ""}):
        with patch.object(
            stage1_provenance.subprocess,
            "run",
            return_value=subprocess.CompletedProcess(
                ["go", "version", "-m", str(compiler)],
                0,
                "path\telisacore/src\nmod\telisacore\t(devel)\n",
                "",
            ),
        ):
            assert stage1_provenance.bootstrap_compiler_kind(compiler) == "stage0"
        with patch.object(
            stage1_provenance.subprocess,
            "run",
            return_value=subprocess.CompletedProcess(
                ["go", "version", "-m", str(compiler)], 1, "", "not a Go executable"
            ),
        ):
            try:
                stage1_provenance.bootstrap_compiler_kind(compiler)
            except RuntimeError as error:
                assert "cannot determine bootstrap compiler stage" in str(error)
            else:
                raise AssertionError("an unproven compiler filename must not be labeled Stage1")


def place_product_after_sources(root, product):
    newest_source_mtime_ns = max(
        path.stat().st_mtime_ns
        for directory in stage1_provenance.SOURCE_DIRS
        for path in (root / directory).rglob("*")
        if path.is_file() and path.suffix in (".elisa", ".elisai")
    )
    product_stat = product.stat()
    os.utime(
        product,
        ns=(product_stat.st_atime_ns, max(product_stat.st_mtime_ns, newest_source_mtime_ns) + 1_000_000_000),
    )


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    for name in stage1_provenance.SOURCE_DIRS:
        (root / name).mkdir(parents=True)
        (root / name / "unit.elisa").write_text("module Unit:\n    pass\n")
    for name in stage1_provenance.BUILD_RECIPES:
        recipe = root / name
        recipe.parent.mkdir(parents=True, exist_ok=True)
        recipe.write_text("build recipe\n")
    product = root / "bin" / "elisac-stage1"
    product.parent.mkdir()
    product.write_bytes(b"stage1 product")

    seed_inputs = stage1_provenance.input_fingerprint(root)
    assert stage1_provenance.check_inputs(root, seed_inputs) == 0
    place_product_after_sources(root, product)
    stage1_provenance.record(root, product, seed_inputs)
    with patch.object(stage1_provenance, "digest_files", side_effect=AssertionError("fast check read source contents")), \
         patch.object(stage1_provenance, "sha256_file", side_effect=AssertionError("fast check rehashed product")):
        assert stage1_provenance.check(root, product) == 0

    source = root / "src" / "unit.elisa"
    source_bytes = source.read_bytes()
    source_stat = source.stat()
    os.utime(source, ns=(source_stat.st_atime_ns, product.stat().st_mtime_ns + 2_000_000_000))
    assert source.read_bytes() == source_bytes
    stale_stderr = io.StringIO()
    with contextlib.redirect_stderr(stale_stderr):
        assert stage1_provenance.check(root, product) == 2
    assert f"{source.relative_to(root).as_posix()} is newer than {product.resolve()}" in stale_stderr.getvalue()
    os.utime(source, ns=(source_stat.st_atime_ns, source_stat.st_mtime_ns))
    assert stage1_provenance.check(root, product) == 0

    manifest_path = stage1_provenance.manifest_path(product)
    manifest = json.loads(manifest_path.read_text())
    manifest["schema"] = "elisa-stage1-provenance-v3"
    manifest.pop("seed_configuration", None)
    manifest_path.write_text(json.dumps(manifest))
    assert stage1_provenance.check(root, product) == 2
    stage1_provenance.record(root, product)

    (root / "src" / "unit.elisa").write_text("module Unit:\n    def changed() -> i64: return 1\n")
    assert stage1_provenance.check_inputs(root, seed_inputs) == 2
    try:
        stage1_provenance.record(root, product, seed_inputs)
    except RuntimeError as error:
        assert "changed during seed" in str(error)
    else:
        raise AssertionError("record accepted sources that changed during seed")
    assert stage1_provenance.check(root, product) == 2

    (root / "src" / "unit.elisa").write_text("module Unit:\n    pass\n")
    (root / "scripts" / "elisac_stage1_seed.sh").write_text("changed build recipe\n")
    assert stage1_provenance.check(root, product) == 2

    (root / "scripts" / "elisac_stage1_seed.sh").write_text("build recipe\n")
    product.write_bytes(b"replaced product")
    assert stage1_provenance.check(root, product) == 2

# An installed snapshot runs with any toolchain of the LLVM release series that seeded
# it: an updated linker does not make it stale, another LLVM series does, its sources
# are still checked, and check-exact still compares the whole seed toolchain.
seeded_toolchain = {"llvm_version": "23.1.6", "external_linker": {"path": "/usr/bin/ld", "sha256": "a" * 64}}
updated_toolchain = {**seeded_toolchain, "external_linker": {"path": "/usr/bin/ld", "sha256": "d" * 64}}
host_llvm = {"llvm_config_path": "/llvm/bin/llvm-config", "llvm_version": "23.1.7"}
producer_variables = ("ELISA_STAGE1_SEED_BOOTSTRAP_BIN", "ELISA_STAGE1_SEED_STAGE0_BIN",
                      "BOOTSTRAP_BIN", "STAGE0_BIN", "ELISACORE_BIN")
with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ):
    for name in producer_variables:
        os.environ.pop(name, None)
    root = Path(directory)
    for name in stage1_provenance.SOURCE_DIRS:
        (root / name).mkdir(parents=True)
        (root / name / "unit.elisa").write_text("module Unit:\n    pass\n")
    for name in stage1_provenance.BUILD_RECIPES:
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text("build recipe\n")
    product = root / "bin" / "elisac-stage1"
    product.parent.mkdir()
    product.write_bytes(b"stage1 product")
    with patch.object(stage1_provenance, "llvm_toolchain_fingerprint", lambda _previous=None, exact=False: seeded_toolchain):
        seed_inputs = stage1_provenance.input_fingerprint(root)
        place_product_after_sources(root, product)
        stage1_provenance.record(root, product, seed_inputs)
    manifest_path = stage1_provenance.manifest_path(product)
    with patch.object(stage1_provenance, "llvm_toolchain_fingerprint", lambda _previous=None, exact=False: updated_toolchain), \
         patch.object(stage1_provenance, "installed_snapshot_toolchain", lambda: dict(host_llvm)):
        with contextlib.redirect_stderr(io.StringIO()):
            assert stage1_provenance.check(root, product) == 2
        manifest = json.loads(manifest_path.read_text())
        manifest_path.write_text(json.dumps({**manifest, "installed_snapshot": True}))
        assert stage1_provenance.check(root, product) == 0
        with contextlib.redirect_stderr(io.StringIO()):
            assert stage1_provenance.check(root, product, exact=True) == 2
        host_llvm["llvm_version"] = "24.0.0"
        llvm_stderr = io.StringIO()
        with contextlib.redirect_stderr(llvm_stderr):
            assert stage1_provenance.check(root, product) == 2
        assert "needs LLVM 23.1, but /llvm/bin/llvm-config is LLVM 24.0.0" in llvm_stderr.getvalue()
        host_llvm["llvm_version"] = "23.1.7"
        (root / "scripts" / "elisac_stage1_seed.sh").write_text("changed build recipe\n")
        with contextlib.redirect_stderr(io.StringIO()):
            assert stage1_provenance.check(root, product) == 2
assert stage1_toolchain_fingerprint.llvm_release("23.1.6") == "23.1"
assert stage1_toolchain_fingerprint.llvm_release("23.1.0git") == "23.1"
assert stage1_toolchain_fingerprint.llvm_release("") is None

stage1_provenance.source_revision = original_revision
stage1_provenance.llvm_toolchain_fingerprint = original_toolchain_fingerprint

# Toolchain file digests may be reused only while the full local file identity is stable.
# In particular, preserve mtime while rewriting a same-size library to model package tools
# that replace bytes while retaining the visible timestamp.
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    bindir = root / "bin"
    libdir = root / "lib"
    custom_libdir = root / "custom-lib"
    bindir.mkdir()
    libdir.mkdir()
    custom_libdir.mkdir()
    library = libdir / "libLLVM-test.dylib"
    library.write_bytes(b"llvm-test-library-v1")
    custom_library = custom_libdir / ("libLLVM.dylib" if sys.platform == "darwin" else "libLLVM.so")
    custom_library.write_bytes(b"custom-llvm-library-v1")
    linker = bindir / "ld"
    linker.write_text(
        f"#!{sys.executable}\n"
        "import sys\n"
        "print('test external linker 1.0')\n"
    )
    linker.chmod(0o755)
    clang = bindir / "clang"
    clang.write_text(
        f"#!{sys.executable}\n"
        "import os, secrets, tempfile\n"
        "import sys\n"
        "args = sys.argv[1:]\n"
        "if '--version' in args:\n"
        "    print('clang version test')\n"
        "elif '-###' in args:\n"
        f"    print({str(linker)!r} + ' -o /dev/null ' + os.path.join(tempfile.gettempdir(), 'null-' + secrets.token_hex(4) + '.o'), file=sys.stderr)\n"
        "else:\n"
        "    raise SystemExit(2)\n"
    )
    clang.chmod(0o755)
    (bindir / "clang++").write_text(clang.read_text())
    (bindir / "clang++").chmod(0o755)
    llvm_config = bindir / "llvm-config"
    llvm_config.write_text(
        f"#!{sys.executable}\n"
        "import sys\n"
        "args = sys.argv[1:]\n"
        "if args == ['--version']:\n"
        "    print('23.1.3')\n"
        "elif args == ['--bindir']:\n"
        f"    print({str(bindir)!r})\n"
        "elif args == ['--cxxflags']:\n"
        "    print('-std=c++17')\n"
        "elif args == ['--libdir']:\n"
        f"    print({str(libdir)!r})\n"
        "elif args == ['--link-shared', '--libfiles']:\n"
        f"    print({str(library)!r})\n"
        "else:\n"
        "    raise SystemExit(2)\n"
    )
    llvm_config.chmod(0o755)
    bootstrap_runtime = root / "bootstrap-runtime.o"
    bootstrap_runtime.write_bytes(b"bootstrap runtime object")
    toolchain_env = {
        "LLVM_CONFIG": str(llvm_config),
        "ELISA_LLVM_BIN_DIR": str(bindir),
        "ELISA_LLVM_LIBDIR": str(libdir),
        "ELISA_CLANG": str(clang),
        "ELISA_LLVM_LIBS": f"-L{custom_libdir} -lLLVM",
        "ELISA_STAGE1_SEED_STAGE0_BIN": str(clang),
        "ELISA_STAGE1_SEED_BOOTSTRAP_KIND": "stage0",
        "ELISA_STAGE1_SEED_CLANG": str(clang),
        "ELISA_STAGE1_SEED_OPT_LEVEL": "-O2",
        "ELISA_STAGE1_SEED_RUNTIME_OBJ": str(bootstrap_runtime),
        "ELISA_STAGE1_SEED_RUNTIME_SHA256": hashlib.sha256(bootstrap_runtime.read_bytes()).hexdigest(),
        "ELISA_LINK_EXE_FLAGS": "-Wl,test-executable",
        "ELISA_LD_DEAD_STRIP": "-Wl,test-dead-strip",
        "ELISA_LD_STACK_512M": "-Wl,test-stack",
    }
    with patch.dict(os.environ, toolchain_env):
        original = stage1_provenance.llvm_toolchain_fingerprint(exact=True)
        repeated = stage1_provenance.llvm_toolchain_fingerprint(exact=True)
        assert repeated == original
        assert "<clang-stage1-probe-object>" in original["external_linker"]["link_command"]
        assert str(Path(original["external_linker"]["link_command"][0]).resolve()) == str(linker.resolve())
        assert "-o" in original["external_linker"]["link_command"]
        assert [item["path"] for item in original["link_libraries"]] == [str(custom_library.resolve())]
        with patch.object(stage1_artifact_fingerprint, "sha256_file", side_effect=AssertionError("unchanged artifact was rehashed")):
            unchanged = stage1_provenance.llvm_toolchain_fingerprint(original)
        assert unchanged == original
        cxx = bindir / "clang++"
        cxx_source = cxx.read_text()
        cxx.write_text(cxx_source + "\n# changed C++ compiler\n")
        cxx_changed = stage1_provenance.llvm_toolchain_fingerprint(original)
        assert cxx_changed["llvm_cxx_artifact"]["sha256"] != original["llvm_cxx_artifact"]["sha256"]
        cxx.write_text(cxx_source)

        alternate_linker = bindir / "ld64"
        alternate_linker.write_text(
            f"#!{sys.executable}\n"
            "import sys\n"
            "print('test alternate external linker 1.0')\n"
        )
        alternate_linker.chmod(0o755)
        clang_source = clang.read_text()
        clang.write_text(clang_source.replace(str(linker), str(alternate_linker)))
        clang_modified = stage1_provenance.llvm_toolchain_fingerprint(original)
        assert clang_modified["external_linker"]["path"] == str(alternate_linker.resolve())
        assert clang_modified["external_linker"]["clang_artifact_sha256"] == clang_modified["clang_artifact"]["sha256"]
        clang.write_text(clang_source)

        custom_before = custom_library.stat()
        custom_library.write_bytes(b"custom-llvm-library-v2")
        os.utime(custom_library, ns=(custom_before.st_atime_ns, custom_before.st_mtime_ns))
        custom_after = custom_library.stat()
        assert custom_after.st_size == custom_before.st_size
        assert custom_after.st_mtime_ns == custom_before.st_mtime_ns
        assert custom_after.st_ctime_ns != custom_before.st_ctime_ns
        custom_changed = stage1_provenance.llvm_toolchain_fingerprint(original)
        assert custom_changed["link_libraries"][0]["sha256"] != original["link_libraries"][0]["sha256"]

        before = library.stat()
        library.write_bytes(b"llvm-test-library-v2")
        os.utime(library, ns=(before.st_atime_ns, before.st_mtime_ns))
        after = library.stat()
        assert after.st_size == before.st_size
        assert after.st_mtime_ns == before.st_mtime_ns
        assert after.st_ctime_ns != before.st_ctime_ns
        unselected_changed = stage1_provenance.llvm_toolchain_fingerprint(original)
        assert unselected_changed["dynamic_libraries"] == custom_changed["dynamic_libraries"]
        assert unselected_changed["link_libraries"] == custom_changed["link_libraries"]
        changed = unselected_changed

        damaged_previous = json.loads(json.dumps(changed))
        damaged_previous["dynamic_libraries"][0]["sha256"] = "not-a-sha256"
        repaired = stage1_provenance.llvm_toolchain_fingerprint(damaged_previous)
        assert repaired["dynamic_libraries"][0]["sha256"] == hashlib.sha256(custom_library.read_bytes()).hexdigest()

        forged_previous = json.loads(json.dumps(changed))
        forged_previous["dynamic_libraries"][0]["sha256"] = "0" * 64
        exact = stage1_provenance.llvm_toolchain_fingerprint(forged_previous, exact=True)
        assert exact["dynamic_libraries"][0]["sha256"] == hashlib.sha256(custom_library.read_bytes()).hexdigest()

        with patch.object(stage1_provenance, "source_revision", lambda _root: "test-toolchain-revision"):
            project = root / "project"
            for name in stage1_provenance.SOURCE_DIRS:
                source = project / name / "unit.elisa"
                source.parent.mkdir(parents=True, exist_ok=True)
                source.write_text("module Unit:\n    pass\n")
            for name in stage1_provenance.BUILD_RECIPES:
                recipe = project / name
                recipe.parent.mkdir(parents=True, exist_ok=True)
                recipe.write_text("build recipe\n")
            product = project / "bin" / "elisac-stage1"
            product.parent.mkdir(parents=True)
            product.write_bytes(b"stage1 product")
            expected = stage1_provenance.input_fingerprint(project)
            assert expected["seed_configuration"]["optimization_level"] == "-O2"
            assert expected["seed_configuration"]["bootstrap_kind"] == "stage0"
            assert expected["seed_configuration"]["bootstrap_runtime_link_mode"] == "static-object"
            assert expected["seed_configuration"]["executable_link_flags"] == "-Wl,test-executable"
            renamed_stage1 = bindir / "renamed-bootstrap"
            renamed_stage1.write_bytes(b"renamed stage1 compiler")
            renamed_stage1.chmod(0o755)
            stage1_provenance.manifest_path(renamed_stage1).write_text(
                json.dumps({
                    "schema": stage1_provenance.SCHEMA,
                    "product_sha256": hashlib.sha256(renamed_stage1.read_bytes()).hexdigest(),
                })
            )
            with patch.dict(os.environ, {
                "ELISA_STAGE1_SEED_BOOTSTRAP_BIN": str(renamed_stage1),
                "ELISA_STAGE1_SEED_BOOTSTRAP_KIND": "",
            }):
                renamed_seed = stage1_provenance.seed_configuration_fingerprint(
                    expected["seed_configuration"], exact=True
                )
            assert renamed_seed["bootstrap_kind"] == "stage1"
            assert renamed_seed["bootstrap_compiler"]["path"] == str(renamed_stage1.resolve())
            with patch.dict(os.environ, {"ELISA_STAGE1_SEED_OPT_LEVEL": "-O3"}):
                changed_seed = stage1_provenance.seed_configuration_fingerprint(
                    expected["seed_configuration"], exact=True
                )
                assert changed_seed["optimization_level"] == "-O3"
                # The seed names the processor. A later check keeps the name, whatever its caller
                # compiles for.
                assert "target_processor" not in changed_seed
                with patch.dict(os.environ, {"ELISA_STAGE1_SEED_TARGET_PROCESSOR": "x86-64-v2"}):
                    named_seed = stage1_provenance.seed_configuration_fingerprint(changed_seed, exact=True)
                assert named_seed["target_processor"] == "x86-64-v2"
                with patch.dict(os.environ, {"ELISACORE_TARGET_CPU": "native"}):
                    assert stage1_provenance.seed_configuration_fingerprint(named_seed, exact=True) == named_seed
            stage1_provenance.record(project, product, expected)
            manifest_path = stage1_provenance.manifest_path(product)
            manifest = json.loads(manifest_path.read_text())
            manifest["llvm_toolchain"]["dynamic_libraries"][0]["sha256"] = "0" * 64
            manifest_path.write_text(json.dumps(manifest))
            assert stage1_provenance.check(project, product, exact=True) == 2

# Reusing a verified Stage1 from another checkout must validate its recorded build
# inputs, even while ELISACORE_BIN selects it as the next build's bootstrap.
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory) / "compiler"
    scripts = root / "scripts"
    binary = root / "bin" / "elisac-stage1"
    scripts.mkdir(parents=True)
    binary.parent.mkdir()
    binary.write_text("#!/bin/sh\nexit 0\n")
    binary.chmod(0o755)
    (scripts / "platform.sh").write_text("#!/usr/bin/env bash\n:\n")
    (scripts / "stage1_provenance.py").write_text(
        "import os, sys\n"
        "assert sys.argv[1] == 'check'\n"
        "assert not any(os.environ.get(name) for name in (\n"
        "    'ELISA_STAGE1_SEED_BOOTSTRAP_BIN', 'ELISA_STAGE1_SEED_STAGE0_BIN',\n"
        "    'BOOTSTRAP_BIN', 'STAGE0_BIN', 'ELISACORE_BIN'))\n"
    )
    environment = os.environ.copy()
    environment.update({
        "ELISA_STAGE1_SEED_BOOTSTRAP_KIND": "stage1",
        "ELISA_STAGE1_SEED_BOOTSTRAP_BIN": "/selected/new-bootstrap",
        "ELISA_STAGE1_SEED_STAGE0_BIN": "/selected/new-stage0",
        "BOOTSTRAP_BIN": "/selected/legacy-bootstrap",
        "STAGE0_BIN": "/selected/legacy-stage0",
        "ELISACORE_BIN": "/selected/elisa-core",
    })
    check = subprocess.run(
        ["bash", str(Path(__file__).resolve().parents[1] / "assert_stage0_fresh.sh"), str(binary)],
        env=environment,
        capture_output=True,
        text=True,
        check=False,
    )
    assert check.returncode == 0, check.stderr

# A bootstrap compiler is identified by its digest, not by where it lies: the seed
# records a copy, and the same compiler named through ELISACORE_BIN must match it.
recorded_bootstrap = {"path": "/seed-inputs/compiler", "sha256": "a" * 64, "inode": 1, "size": 9}
same_bytes_elsewhere = {"path": "/installed/elisac-stage0", "sha256": "a" * 64, "inode": 2, "size": 9}
other_bytes = {"path": "/seed-inputs/compiler", "sha256": "b" * 64, "inode": 1, "size": 9}
assert (stage1_toolchain_fingerprint.toolchain_content_view({"bootstrap_compiler": recorded_bootstrap})
        == stage1_toolchain_fingerprint.toolchain_content_view({"bootstrap_compiler": same_bytes_elsewhere}))
assert (stage1_toolchain_fingerprint.toolchain_content_view({"bootstrap_compiler": recorded_bootstrap})
        != stage1_toolchain_fingerprint.toolchain_content_view({"bootstrap_compiler": other_bytes}))
# A path with no digest beside it stays part of the view.
assert (stage1_toolchain_fingerprint.toolchain_content_view({"clang": {"path": "/a"}})
        != stage1_toolchain_fingerprint.toolchain_content_view({"clang": {"path": "/b"}}))

# A product stays usable when what it was built with is removed, but not when that has changed.
with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ):
    os.environ.pop("ELISACORE_BIN", None)
    seed_compiler = Path(directory) / "compiler"
    seed_compiler.write_bytes(b"compiler")
    built_with = {"bootstrap_kind": "stage1", "bootstrap_compiler": stage1_provenance.fingerprint_artifact(seed_compiler)}
    configuration = stage1_provenance.seed_configuration_fingerprint(built_with)
    seed_compiler.write_bytes(b"another compiler")
    assert stage1_provenance.seed_configuration_fingerprint(built_with) != configuration
    seed_compiler.unlink()
    assert stage1_provenance.seed_configuration_fingerprint(built_with) == configuration

print("stage1 provenance: exact source, recipe and product fingerprints verified")
