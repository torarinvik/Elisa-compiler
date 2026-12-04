"""Measure checked, linked O0 Stage1 rebuilds on a private export of HEAD (macOS)."""
import argparse
import hashlib
from itertools import zip_longest
import json
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
REBUILD_TIMEOUT_SECONDS = 10
EDIT_VALUES = (102, 203, 104, 205, 106)
EDITS = {
    "body": ("src/driver/emit_edir/core_ir_artifacts.elisa",
             "CONSTANT_OPCODE, program.left, program.left_position", 2),
    "binding": ("src/driver/pymodule/value_conversion/struct_py_to_c.elisa", "expects a writable, aligned,", 1),
    "declaration": ("src/driver/emit_edir.elisa", "const PROGRAM_VERSION: u32 = 8", 1),
}


def timed_build(source, out, env, label, *, cold=False):
    times = []
    while True:
        log = out / f"{label}-{len(times) + 1}.log"
        with log.open("w") as stream:
            start = time.monotonic()
            status = subprocess.run(
                [sys.executable, "scripts/run_with_timeout.py", str(REBUILD_TIMEOUT_SECONDS), "--", "bash", HERE / "build.sh"],
                cwd=source, env=env, stdout=stream, stderr=subprocess.STDOUT,
            ).returncode
            times.append(time.monotonic() - start)
        print(f"{label} invocation {len(times)}: {times[-1]:.3f}s, exit {status}", flush=True)
        if status == 0:
            return times
        if cold and status == 75 and "checkpoint saved" in log.read_text() and len(times) < 32:
            continue
        raise SystemExit(f"Rebuild stopped with exit {status}. See {log}")


def diagnostic_lines(log):
    with log.open("rb") as stream:
        for line in stream:
            if b": warning:" in line or b": error:" in line:
                yield line


def verify_diagnostics(out, cold_log):
    # Compare after all timings so scanning logs cannot affect the measured interval.
    expected = list(diagnostic_lines(cold_log))
    for kind in EDITS:
        labels = [f"{kind}-{cycle}" for cycle in range(1, len(EDIT_VALUES) + 1)] + [f"restore-{kind}"]
        for label in labels:
            log = out / f"{label}-1.log"
            for index, (actual, baseline) in enumerate(zip_longest(diagnostic_lines(log), expected), 1):
                if actual != baseline:
                    raise SystemExit(f"Diagnostic {index} differs between {log} and {cold_log}")
    return len(expected)


def emit(source, env, mode, output, fixture):
    subprocess.run(["bash", "scripts/elisac_stage1.sh", "-emit", mode, "-o", output, fixture],
                   cwd=source, env=env, check=True)


def verify_binding(source, out, env, marker):
    artifact = out / marker
    artifact.mkdir()
    emit(source, env, "pymodule-so", artifact / "writable_record.so",
         "test/repro/python_modules/structs_and_buffers/pymodule_writable_record.elisa")
    probe = """from array import array
from writable_record import update
import sys
try:
    update(dict(values=array('f', [0]), counter=[]))
except TypeError as error:
    if sys.argv[1] not in str(error):
        raise
else:
    raise RuntimeError('incompatible record accepted')
"""
    subprocess.run([sys.executable, "-E", "-c", probe, marker], cwd=artifact, check=True)


def measure_edits(source, out, env, baseline, fixture, kind):
    relative, needle, occurrences = EDITS[kind]
    file = source / relative
    original = file.read_text()
    if original.count(needle) != occurrences:
        raise SystemExit(f"Edit fixture no longer matches {relative}")
    times = []
    try:
        for cycle, value in enumerate(EDIT_VALUES, 1):
            marker = f"revision-{value}"
            if kind == "body":
                replacement = needle.replace("program.left,", f"{value},")
            elif kind == "binding":
                replacement = f"{marker} {needle}"
            else:
                replacement = needle.replace("= 8", f"= {value}")
            file.write_text(original.replace(needle, replacement))
            label = f"{kind}-{cycle}"
            elapsed, = timed_build(source, out, env, label)
            if kind == "binding":
                verify_binding(source, out, env, marker)
            else:
                artifact = out / f"{label}.edir"
                emit(source, env, "edir", artifact, fixture)
                expected = bytearray(baseline)
                offset, width = (79, 8) if kind == "body" else (4, 4)
                expected[offset:offset + width] = value.to_bytes(width, "little")
                if artifact.read_bytes() != expected:
                    raise SystemExit(f"{label}: emitted artifact differs from the expected edit")
            times.append(elapsed)
    finally:
        file.write_text(original)
    return dict(seconds=times, median=statistics.median(times), slowest=max(times))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage0", type=Path, required=True, help="existing Stage0 executable")
    parser.add_argument("--output", type=Path, required=True, help="new directory for cache, logs and results")
    parser.add_argument("--partitions", type=int, default=96,
                        help="number of native object partitions (1 to 128, default 96)")
    parser.add_argument("--bootstrap-step-seconds", type=float,
                        help="cap each cold analysis step before checkpointing (0.001 to 15)")
    args = parser.parse_args()
    if args.bootstrap_step_seconds is not None and not 0.001 <= args.bootstrap_step_seconds <= 15:
        parser.error("--bootstrap-step-seconds must be from 0.001 to 15")
    if not 1 <= args.partitions <= 128:
        parser.error("--partitions must be from 1 to 128")
    stage0 = args.stage0.resolve(strict=True)
    if sys.platform != "darwin" or not stage0.is_file() or not os.access(stage0, os.X_OK):
        parser.error("this benchmark requires macOS and an executable Stage0")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    source = out / "source"
    source.mkdir()
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    with subprocess.Popen(["git", "archive", revision], cwd=ROOT, stdout=subprocess.PIPE) as archive:
        try:
            subprocess.run(["tar", "-xf", "-", "-C", source], stdin=archive.stdout, check=True)
        finally:
            archive.stdout.close()
        if archive.wait():
            raise SystemExit("Could not export the benchmark sources")
    # Runtime provenance is resolved relative to the running product in bin/.
    product = out / "product"
    (product / "bin").mkdir(parents=True)
    (product / "elisacore_std").symlink_to(source / "elisacore_std", target_is_directory=True)
    host_env = {k: v for k, v in os.environ.items() if not k.startswith(("ELISA_", "ELISAC_", "ELISACORE_"))}
    env = dict(host_env, BENCH_STAGE0=str(stage0), BENCH_OUTPUT=str(out),
               ELISAC_BUILD_CACHE_DIR=str(out / "cache"), ELISA_LLVM_BRIDGE_CACHE_DIR=str(out / "bridge-cache"),
               XDG_CACHE_HOME=str(out / "xdg"), ELISACORE_SMT_CACHE_DIR=str(out / "proofs"),
               ELISACORE_SMT_CACHE_DECLINED="1", ELISACORE_RETAINED_SERVER="", ELISA_REBUILD_SUPERVISED="1",
               ELISACORE_TRUSTED_RUNTIME_SOURCE=str(source / "elisacore_std/elisacore_runtime_concurrency.elisa"),
               ELISACORE_OBJECT_PARTITIONS=str(args.partitions), ELISACORE_PARALLEL_OPT="1", ELISACORE_PARALLEL_IR="1",
               GOGC="300", ELISA_EDIR_SOURCE_ROOT=str(out), ELISA_STAGE1_BIN=str(product / "bin/elisac-stage1"),
               PYTHON_BIN=sys.executable)
    cold_env = env.copy()
    if args.bootstrap_step_seconds is not None:
        cold_env["ELISACORE_ANALYSIS_BOOTSTRAP_SECONDS"] = str(args.bootstrap_step_seconds)
    cold = timed_build(source, out, cold_env, "cold", cold=True)
    subprocess.run(["bash", "scripts/build_runtime_object.sh"], cwd=source, env=env, check=True)
    fixture = out / "number.elisa"
    fixture.write_text("def main() -> i64: return 42\n")
    artifact = out / "baseline.edir"
    emit(source, env, "edir", artifact, fixture)
    baseline = artifact.read_bytes()
    if int.from_bytes(baseline[79:87], "little") != 42 or int.from_bytes(baseline[4:8], "little") != 8:
        raise SystemExit("Baseline EDIR layout changed. Update the benchmark fixture.")
    baseline_driver = hashlib.sha256((out / "driver.o").read_bytes()).digest()
    report = dict(stage1_revision=revision, stage0=str(stage0),
                  stage0_sha256=hashlib.sha256(stage0.read_bytes()).hexdigest(),
                  host=platform.platform(), python=sys.version.split()[0], optimization="O0", partitions=args.partitions,
                  rebuild_timeout_seconds=REBUILD_TIMEOUT_SECONDS,
                  bootstrap_step_seconds=args.bootstrap_step_seconds,
                  cold_invocations=cold, cold_total=sum(cold), warm_edits={})
    for kind in EDITS:
        report["warm_edits"][kind] = measure_edits(source, out, env, baseline, fixture, kind)
        # measure_edits restored the source. Relink it before the next series
        # so reversing the prior edit cannot count toward the next timing.
        label = f"restore-{kind}"
        timed_build(source, out, env, label)
        if hashlib.sha256((out / "driver.o").read_bytes()).digest() != baseline_driver:
            raise SystemExit(f"{label}: restored driver object differs from the cold build")
        restored = out / f"{label}.edir"
        emit(source, env, "edir", restored, fixture)
        if restored.read_bytes() != baseline:
            raise SystemExit(f"{label}: restored compiler differs from the baseline fixture")
    report["diagnostic_lines_per_build"] = verify_diagnostics(out, out / f"cold-{len(cold)}.log")
    encoded = json.dumps(report, indent=2)
    (out / "results.json").write_text(encoded + "\n")
    print(encoded)


if __name__ == "__main__":
    main()
