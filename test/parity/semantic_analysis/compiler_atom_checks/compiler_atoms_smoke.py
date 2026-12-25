#!/usr/bin/env python3
"""Run focused compiler-function probes, with a 30-second cap per command.

Uses the selected stage0 compiler (ELISACORE_BIN) to compile the current Elisa
implementation. This checks runtime behavior of the sliced functions, not a
complete stage1 build. Most probes use -permissive for dependency contracts that
the isolated unit cannot prove; source checks and SMT remain enabled. The
pymodule_struct_typedef, try_fallback_source, authority_coverage,
authority_annotation_index, iterator_alias_resolution, lmut_scope,
loop_program_view, type_region_suffix, holder_view_depth, holder_view_wrappers, and
holder_comprehension_alias probes use -strict.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "scripts/host_environment"))
import elisa_platform

COMPILER = os.environ.get("ELISACORE_BIN", str(ROOT / "../../Go projects/Elisa-core/compiler/bin/elisac"))
LLVM_CONFIG = os.environ.get("LLVM_CONFIG") or shutil.which("llvm-config") or "/opt/homebrew/opt/llvm/bin/llvm-config"
ATOMS = ("semantic", "backend", "annotation_chains", "borrow_replay", "thread_shareability", "exclusivity", "readonly_ref", "error_union", "errorset_param_identity", "errorset_wrapper_return_visibility", "errorset_shadow_identity", "errorset_empty_subset", "or_constants", "region_assignment", "region_selector_store", "region_tuple_replay", "region_loop_tail", "region_empty_iterable_catchability", "region_call_argument_catchability", "incremental_empty_body", "firm_extern_index", "pymodule_struct_typedef", "try_fallback_source", "catch_marker_identity", "region_false_guard", "catch_totality_offset_identity", "authority_coverage", "authority_annotation_index", "iterator_alias_resolution", "lmut_scope", "loop_program_view", "type_region_suffix", "holder_view_depth", "holder_view_wrappers", "foreign_handle_flow", "holder_comprehension_alias", "try_fallible_entry", "try_destination_occurrence", "cast_constant_truncated", "type_path_alias", "destructured_store", "binding_alias_metadata", "progress_empty_strings", "raise_error_families", "module_alias_scope")
selected_atoms = sys.argv[1:] or ATOMS
if any(atom not in ATOMS for atom in selected_atoms):
    raise SystemExit(f"Choose atom names from: {', '.join(ATOMS)}")


def run(args, **kwargs):
    # Stage0 may save an analysis checkpoint and exit 75 ("rerun the same build to
    # continue"); the same command then resumes from it.
    # The bound catches a hang. An atom compiles a slice of the compiler, which takes a few
    # seconds alone and well past 30 under a loaded gate.
    while True:
        try:
            result = subprocess.run(args, capture_output=True, text=True, timeout=300, **kwargs)
        except subprocess.TimeoutExpired:
            raise SystemExit(f"300-second timeout: {args[0]}")
        if result.returncode != 75 or args[0] != COMPILER:
            break
    if result.returncode:
        output = result.stdout + result.stderr
        details = "\n".join(line for line in output.splitlines() if "warning:" not in line)
        raise SystemExit(f"command failed ({result.returncode}): {args[0]}\n{details}")
    return result.stdout


run(["bash", str(ROOT / "scripts/assert_stage0_fresh.sh"), COMPILER])

with tempfile.TemporaryDirectory(prefix="elisa-compiler-atoms-") as work:
    work = Path(work)
    hooks = work / "hooks.c"
    hooks.write_text(run(["bash", str(ROOT / "scripts/write_profiler_hook_fallbacks.sh")]))
    env = dict(os.environ)
    env["ELISACORE_TRUSTED_RUNTIME_SOURCE"] = str(ROOT / "elisacore_std/elisacore_runtime_concurrency.elisa")
    env.setdefault("ELISACORE_SMT_CACHE_DIR", str(Path.home() / ".cache/elisac-smt-proofs"))
    env.setdefault("ELISACORE_SMT_CACHE_DECLINED", "1")
    # The Stage0 cache (tools/s0cache, which the gate puts in ELISACORE_BIN) stores object
    # builds only for an explicit worker count, and keys them on the source's path. Each
    # slice therefore keeps one path from run to run below build/, replaced only when its
    # text changes, so an atom whose compiler functions did not change is answered from
    # the cache instead of compiled again (about four seconds an atom).
    env.setdefault("ELISACORE_CODEGEN_JOBS", str(os.cpu_count() or 1))
    slices = ROOT / "build/compiler-atoms"
    slices.mkdir(parents=True, exist_ok=True)
    for atom in selected_atoms:
        started = time.perf_counter()
        unit = ROOT / ("src/backend/codegen.elisa" if atom == "backend" else "src/driver/elisac.elisa" if atom == "pymodule_struct_typedef" else "src/semantic/semantic.elisa")
        fresh, obj, binary = (work / f"{atom}{ext}" for ext in (".elisa", ".o", ""))
        source = slices / f"{atom}.elisa"
        probe_name = f"compiler_{atom}.elisa" if atom in ("semantic", "backend") else f"{atom}.elisa"
        # Each probe sits in one topic folder below test/atoms, and its name occurs once there.
        probe = next((ROOT / "test/atoms").glob(f"*/{probe_name}"))
        run([sys.executable, str(ROOT / "scripts/development_probes/compiler_atom_slice.py"), str(unit),
             str(probe), str(fresh)])
        if not source.is_file() or source.read_bytes() != fresh.read_bytes():
            shutil.copyfile(fresh, source)
        proof_mode = "-strict" if atom in ("pymodule_struct_typedef", "try_fallback_source", "authority_coverage", "authority_annotation_index", "iterator_alias_resolution", "lmut_scope", "loop_program_view", "type_region_suffix", "holder_view_depth", "holder_view_wrappers", "foreign_handle_flow", "holder_comprehension_alias", "try_fallible_entry", "type_path_alias", "destructured_store", "binding_alias_metadata", "module_alias_scope") else "-permissive"
        run([COMPILER, "-emit", "obj", proof_mode, "-O0", "-o", str(obj), str(source)], env=env)
        flags = list(elisa_platform.EXE_LINK)
        # The linkers for ELF want every function defined, also those that they then drop, and
        # the slice of the driver holds the whole backend.
        objects, libraries = [str(obj)], []
        if atom == "backend" or (atom == "pymodule_struct_typedef" and elisa_platform.LINUX):
            bridge = work / "llvm_bridge.o"
            run(["bash", str(ROOT / "scripts/build_stage1_llvm_bridge.sh"), str(bridge)])
            objects.append(str(bridge))
            flags += [f"-L{elisa_platform.LLVM_LIBDIR}", f"-Wl,-rpath,{elisa_platform.LLVM_LIBDIR}"]
            libraries = [*elisa_platform.LLVM_LIBS, "-lc++" if elisa_platform.DARWIN else "-lstdc++"]
        # Linux O0 objects can keep unused runtime functions in the same text
        # section as the probe. Supply the standalone host's optional callbacks
        # and ABI-correct va_list helpers, just as the Stage1 seed does.
        runtime_fallbacks = [str(ROOT / "scripts/pymodule_runtime_fallback.c")] if sys.platform.startswith("linux") else []
        run(["clang", *flags, "-o", str(binary), *objects, str(hooks), *runtime_fallbacks, *libraries])
        run([str(binary)])
        print(f"compiler {atom} atoms: ok ({time.perf_counter() - started:.2f}s)")
