#!/usr/bin/env python3
"""Seed known faults into the compiler one at a time and record which gate checks catch each.

A gate check earns its time by failing for a compiler defect that no cheaper check catches.
This tool measures that. For each fault in faults.tsv it:

1. replaces the fault's text in the compiler sources of a checkout reserved for this tool;
2. builds that checkout's Stage1 product with a CLEAN bootstrap: an installed snapshot of the
   unfaulted product, never a faulted one, so one fault cannot leak into the next build;
3. runs the chosen gate checks with run_all.sh --profile 'only:...' and records each check's
   verdict;
4. restores the source byte for byte, with its modification time.

    replay_faults.py --checkout DIR --bootstrap PREFIX --checks 'a.sh b.sh' [--faults f01,f07]
                     [--table faults.tsv] [--results results.tsv]

DIR must be a dedicated worktree whose product is fresh before the first fault. PREFIX is a
snapshot installed from that fresh product (ELISAC_PREFIX=PREFIX scripts/install_stage1.sh).
The checks run from DIR, so do not run anything else from it meanwhile. Results are appended
to the results table as fault<TAB>check<TAB>verdict, where the verdict is `caught` (the check
failed), `missed` (it passed), or `build-failed` (the faulted compiler could not be built,
which already catches the fault at build time).
"""
import argparse
import csv
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent


def read_faults(table):
    with open(table, newline="") as handle:
        rows = list(csv.DictReader(handle, delimiter="\t", quoting=csv.QUOTE_NONE))
    for row in rows:
        for key in ("id", "file", "old", "new"):
            if not row.get(key):
                raise SystemExit(f"{table}: fault {row.get('id')} lacks {key}")
    return rows


def apply_fault(checkout, fault):
    path = checkout / fault["file"]
    original = path.read_bytes()
    stat = path.stat()
    old, new = fault["old"].encode(), fault["new"].encode()
    if original.count(old) != 1:
        raise SystemExit(f"fault {fault['id']}: text occurs {original.count(old)} times in {fault['file']}")
    path.write_bytes(original.replace(old, new))
    return path, original, (stat.st_atime_ns, stat.st_mtime_ns)


def restore(path, original, times):
    path.write_bytes(original)
    os.utime(path, ns=times)


def build(checkout, bootstrap, log):
    runtime = bootstrap / "stage1/build/runtime/elisacore_runtime.o"
    digest = subprocess.run(["shasum", "-a", "256", str(runtime)], capture_output=True, text=True,
                            check=True).stdout.split()[0]
    environment = dict(os.environ,
                       ELISACORE_BIN=str(bootstrap / "stage1/bin/elisac-stage1"),
                       ELISA_STAGE1_SEED_BOOTSTRAP_KIND="stage1",
                       ELISA_STAGE1_SEED_RUNTIME_OBJ=str(runtime),
                       ELISA_STAGE1_SEED_RUNTIME_SHA256=digest,
                       ELISA_STAGE1_SEED_OPT_LEVEL=os.environ.get("ELISA_STAGE1_SEED_OPT_LEVEL", "-O1"),
                       ELISA_STAGE1_PARTITION_OPTIMIZE="1",
                       ELISA_STAGE1_PART_CACHE_DIR=str(checkout / "build/stage1-part-cache"))
    with open(log, "wb") as output:
        status = subprocess.run(["bash", str(checkout / "scripts/elisac_stage1.sh"), "--seed"],
                                cwd=checkout, env=environment, stdout=output, stderr=subprocess.STDOUT).returncode
    return status == 0


def run_checks(checkout, checks, log):
    environment = dict(os.environ, ELISA_GATE_NO_CACHE="1", ELISA_GATE_QUIET="1")
    environment.pop("ELISA_STAGE1_BIN", None)
    with open(log, "wb") as output:
        subprocess.run(["bash", str(checkout / "test/parity/run_all.sh"), "--profile", "only:" + " ".join(checks)],
                       cwd=checkout, env=environment, stdout=output, stderr=subprocess.STDOUT)
    verdicts = {}
    for line in Path(log).read_text(errors="replace").splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[0] in ("ok", "FAIL") and parts[1].endswith("s"):
            name = " ".join(parts[2:]).replace(" (cached)", "")
            base = name.split(" [")[0]
            verdict = "caught" if parts[0] == "FAIL" else "missed"
            if verdicts.get(base) != "caught":
                verdicts[base] = verdict
    return verdicts


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--checkout", required=True, type=Path)
    parser.add_argument("--bootstrap", required=True, type=Path)
    parser.add_argument("--checks", required=True)
    parser.add_argument("--faults", default="")
    parser.add_argument("--table", type=Path, default=HERE / "faults.tsv")
    parser.add_argument("--results", type=Path, default=Path("fault_results.tsv"))
    parser.add_argument("--logs", type=Path, default=Path("fault_logs"))
    arguments = parser.parse_args()
    checkout = arguments.checkout.resolve()
    checks = arguments.checks.split()
    wanted = set(filter(None, arguments.faults.split(",")))
    arguments.logs.mkdir(parents=True, exist_ok=True)
    faults = [fault for fault in read_faults(arguments.table) if not wanted or fault["id"] in wanted]
    with open(arguments.results, "a") as results:
        for fault in faults:
            started = time.time()
            path, original, times = apply_fault(checkout, fault)
            try:
                built = build(checkout, arguments.bootstrap.resolve(), arguments.logs / f"{fault['id']}.build.log")
                if built:
                    verdicts = run_checks(checkout, checks, arguments.logs / f"{fault['id']}.checks.log")
                else:
                    verdicts = {check.rstrip("*"): "build-failed" for check in checks}
            finally:
                restore(path, original, times)
            for check in checks:
                results.write(f"{fault['id']}\t{check}\t{verdicts.get(check.rstrip('*'), 'not-run')}\n")
            results.flush()
            caught = sorted(check for check, verdict in verdicts.items() if verdict != "missed")
            print(f"{fault['id']} {fault.get('area', '')}: {len(caught)} of {len(checks)} checks catch it "
                  f"({time.time() - started:.0f} s){': ' + ', '.join(caught) if caught else ''}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
