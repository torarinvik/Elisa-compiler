"""Run the gate's checks on a pool of workers, longest first.

gate_dispatch.py RESULT_DIR REPO_ROOT JOBS

RESULT_DIR/cmdlist holds one record per check (result directory, name, command words) and may
sit beside serial_lane.sh and oracle_lane.sh, each with a *_lane.names list of its members.
Every check and each lane is one pool job. Jobs start in order of their last measured time,
longest first, so the long poles never wait behind short checks while the pool drains; a job
never measured keeps its place in the list after every job measured longer than
UNMEASURED_SECONDS.
"""
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

UNMEASURED_SECONDS = 60
SHARD_NAME = re.compile(r"^(?P<base>.*) \[\d+/(?P<count>\d+)\]$")


def restore_linker_environment():
    for name in ("LIBRARY_PATH", "SDKROOT"):
        present = os.environ.pop(f"ELISA_GATE_DISPATCH_{name}_SET")
        value = os.environ.pop(f"ELISA_GATE_DISPATCH_{name}_VALUE")
        if present:
            os.environ[name] = value
        else:
            os.environ.pop(name, None)


def read_timings(root):
    """The recorded seconds per check name: the live file wins over the committed one."""
    times = {}
    for path in (os.path.join(root, "test/parity/shared/gate_runner/gate_timings.tsv"),
                 os.path.join(root, "build/gate-timings.tsv")):
        try:
            with open(path) as timings:
                for line in timings:
                    name, _, seconds = line.rstrip("\n").partition("\t")
                    if seconds.isdigit() and not line.startswith("#"):
                        times[name] = int(seconds)
        except OSError:
            pass
    return times


def expected_seconds(name, times):
    """A check's last measured time; a shard never measured alone gets its sweep's share."""
    if name in times:
        return times[name]
    shard = SHARD_NAME.match(name)
    if shard and shard["base"] in times:
        count = int(shard["count"])
        return (times[shard["base"]] + count - 1) // count
    return UNMEASURED_SECONDS


def run_check(root, record):
    args = [a.decode() for a in record.split(b"\0") if a != b""]
    if len(args) < 3:
        print("parity dispatcher: invalid check record", file=sys.stderr)
        return 1
    result = subprocess.run(["bash", os.path.join(root, "test/parity/run_all.sh"), "--exec-one", *args])
    if result.returncode:
        print(f"parity dispatcher: worker {args[1]!r} exited {result.returncode}", file=sys.stderr)
    return result.returncode


def run_lane(script):
    return subprocess.run(["bash", script]).returncode


def pool_jobs(result_dir, root, times):
    """(expected seconds, job) for every check record and lane, in list order."""
    blob = open(os.path.join(result_dir, "cmdlist"), "rb").read()
    jobs = []
    for record in (r for r in blob.split(b"\0\0") if r.strip(b"\0")):
        fields = [field for field in record.split(b"\0") if field != b""]
        name = fields[1].decode() if len(fields) > 1 else ""
        jobs.append((expected_seconds(name, times), lambda r=record: run_check(root, r)))
    for lane in ("serial_lane", "oracle_lane"):
        script = os.path.join(result_dir, f"{lane}.sh")
        if not os.path.exists(script):
            continue
        try:
            with open(os.path.join(result_dir, f"{lane}.names")) as names:
                seconds = sum(expected_seconds(name.rstrip("\n"), times) for name in names)
        except OSError:
            seconds = UNMEASURED_SECONDS
        jobs.append((seconds, lambda s=script: run_lane(s)))
    return jobs


def main():
    restore_linker_environment()
    result_dir, root, workers = sys.argv[1], sys.argv[2], int(sys.argv[3])
    jobs = pool_jobs(result_dir, root, read_timings(root))
    # sorted() is stable, so checks with equal times keep the order run_all.sh listed them in.
    ordered = sorted(jobs, key=lambda job: -job[0])
    with ThreadPoolExecutor(max_workers=workers) as pool:
        statuses = [future.result() for future in [pool.submit(job) for _, job in ordered]]
    return 1 if any(statuses) else 0


if __name__ == "__main__":
    sys.exit(main())
