#!/usr/bin/env python3
"""Compile-time regression guard: stage1 compiling its own large source unit.

Nothing measured compile time before this. That is not a theoretical gap — a change that made
`sview(base, start, end)` clamp against `strlen` put a full-source scan in the lexer's
identifier path, `parse_report` went 30s -> 76s, and the only symptom anywhere was the
differential corpus reporting "2 declines exceeds baseline 1", because a timeout is counted as
a DECLINE. A slowdown looked like an acceptance regression.

What it records is a RATIO, not seconds: stage1 compiling its own source, over `clang -O2` on
a fixed C file that never changes with this repository. The C file is compiled several
times per sample and sampled around the Stage1 compiles, because a single compile of it is
too short to time steadily. The baseline is refreshed when the
compiler source grows materially or the host's clang toolchain changes; the gate runs six checks
at a time, so
an absolute number measured there is worthless — a past session built a whole optimisation plan
on timings that were 500x distorted by exactly that. Even CPU time is not immune (measured 15.4s
idle and 26.8s while the gate ran, a 1.7x swing), so the yardstick has to be inside the same
run. Contention scales both terms and cancels.

Threshold is deliberately loose — this is a guard against a 2x-class regression, not a
benchmark. Re-record the fixture only after verifying an optimized stage1 seed on a quiet host.
Under load the ratio FALLS (clang
suffers more from contention than stage1 does: measured 36.5 idle, 25.9 with four competing
compiles), so a busy machine can only MASK a regression here, never invent one. That is the
direction a gate check should fail in.
"""
import os, pathlib, resource, subprocess, sys, tempfile

ROOT = pathlib.Path(os.environ["REPO_ROOT"])
BIN = pathlib.Path(os.environ.get("ELISA_STAGE1_BIN", ROOT / "bin" / "elisac-stage1"))
BASELINE = ROOT / "test" / "fixtures" / "compile_cpu.baseline"
REFERENCE_C = ROOT / "test" / "fixtures" / "compile_cpu_reference.c"
LIMIT = float(os.environ.get("COMPILE_CPU_LIMIT", "1.5"))
REFERENCE_COMPILES = 10

def child_cpu():
    r = resource.getrusage(resource.RUSAGE_CHILDREN)
    return r.ru_utime + r.ru_stime

def reference_cpu(work):
    """CPU seconds of one reference compile, averaged over REFERENCE_COMPILES of them.

    One compile is too short to time: scheduling alone moves it by a third, and the ratio
    with it. None when clang cannot build the workload.
    """
    before = child_cpu()
    for _ in range(REFERENCE_COMPILES):
        r = subprocess.run(["clang", "-O2", "-c", str(REFERENCE_C), "-o", os.path.join(work, "ref.o")],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600)
        if r.returncode != 0:
            return None
    return (child_cpu() - before) / REFERENCE_COMPILES

def main():
    work = tempfile.mkdtemp()
    # Compile the actual source file so the compiler can attribute trusted
    # runtime declarations to their defining include files.
    source = ROOT / "src" / "driver" / "elisac.elisa"
    rebuild_guard = ROOT / "test" / "parity" / "shared" / "compiler_rebuild_timeout.sh"
    # A full compile of the unchanged driver is what this measures, so it runs cold by
    # design: no incremental cache, under the cold guard rather than the after-edit limit.
    command = ["bash", str(rebuild_guard), "--stage1-cold", str(BIN), "-o", os.path.join(work, "out.o"), str(source)]
    # The yardstick is sampled before, between and after the Stage1 compiles, so it sees the
    # same machine state they do, and the middle sample is used.
    samples = [reference_cpu(work)]
    best = None
    # Up to two runs, keep the FASTER: one slow sample from a scheduling hiccup should not
    # fail a guard whose whole point is catching a systematic change. The second run is
    # needed only when the first is over the limit; a passing first run is the answer.
    baseline_ratio = float(BASELINE.read_text().strip()) if BASELINE.exists() else None
    for _ in range(2):
        before = child_cpu()
        r = subprocess.run(command, stdout=subprocess.DEVNULL,
                           stderr=subprocess.PIPE, text=True, errors="replace")
        used = child_cpu() - before
        if r.returncode != 0:
            print(f"compile_cpu FAILED: stage1 exited {r.returncode} on its own source")
            print("\n".join(r.stderr.splitlines()[-20:]), file=sys.stderr)
            return 1
        best = used if best is None else min(best, used)
        samples.append(reference_cpu(work))
        if None in samples or baseline_ratio is None:
            break
        if best / sorted(samples)[len(samples) // 2] / baseline_ratio <= LIMIT:
            break
    if None in samples:
        print("compile_cpu SKIP: clang could not build the reference workload")
        return 0
    reference = sorted(samples)[len(samples) // 2]
    if reference <= 0:
        print("compile_cpu SKIP: reference workload measured as zero")
        return 0
    measured = best / reference
    if not BASELINE.exists():
        BASELINE.write_text(f"{measured:.1f}\n")
        print(f"compile_cpu: recorded baseline {measured:.1f} (stage1 CPU / clang CPU)")
        return 0
    baseline = float(BASELINE.read_text().strip())
    ratio = measured / baseline
    print(f"compile_cpu: {measured:.1f} stage1/clang vs baseline {baseline:.1f} ({ratio:.2f}x); "
          f"stage1 {best:.1f}s CPU, reference {reference:.2f}s")
    if ratio > LIMIT:
        print(f"compile_cpu FAILED: {ratio:.2f}x the baseline (limit {LIMIT:.2f}x). "
              f"Investigate before re-baselining — a slowdown here shows up elsewhere as a "
              f"phantom DECLINE.")
        return 1
    if ratio < 0.5:
        print(f"compile_cpu: {ratio:.2f}x — if the machine was idle this is a real improvement; "
              f"re-record the baseline (rm {BASELINE.relative_to(ROOT)} and re-run on an idle "
              f"machine) so the guard stays tight.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
