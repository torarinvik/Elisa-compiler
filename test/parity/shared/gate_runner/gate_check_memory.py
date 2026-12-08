"""Peak memory of the gate's checks: measured while they run, recorded for the next run.

The dispatcher (gate_dispatch.py) starts a check only while the peaks it expects of the
running checks fit in the memory the host had free when the gate began. A check's expected
peak is the largest resident memory its process tree reached in the last run that measured
it (build/gate-memory.tsv), else in a committed measurement (gate_memory.tsv), else
UNMEASURED_KB. A shard never measured alone expects its whole sweep's peak: a sweep's peak
comes from the programs it compiles at once, which every shard does too.

Each row is `name<TAB>peak KB<TAB>ELISA_JOBS`: the programs a check compiled at once when it
was measured. A run that gives each check more of them expects the peak scaled up by the
same factor, which errs high for a check that compiles one large program at a time.

Resident memory is summed over a check's process tree, read with one `ps` per sample on
Linux and macOS alike. Pages that forked processes share count once per process, so the
figure errs high, which is the safe side for admission.
"""
import os
import re
import signal
import subprocess

# What a check never measured is assumed to need: about what a check that compiles small
# programs two or three at a time reaches. The committed table names the checks that need
# much more, and the dispatcher's low-memory guard covers an estimate that is too low.
UNMEASURED_KB = 2 * 1024 * 1024
SHARD_NAME = re.compile(r"^(?P<base>.*) \[\d+/(?P<count>\d+)\]$")
COMMITTED = "test/parity/shared/gate_runner/gate_memory.tsv"
LIVE = "build/gate-memory.tsv"


def current_jobs():
    jobs = os.environ.get("ELISA_JOBS", "")
    return int(jobs) if jobs.isdigit() and int(jobs) > 0 else 1


def read_table(path):
    """{name: (peak KB, ELISA_JOBS)} from one table; a row without jobs counts as one."""
    rows = {}
    try:
        with open(path) as table:
            for line in table:
                if line.startswith("#"):
                    continue
                fields = line.rstrip("\n").split("\t")
                if len(fields) >= 2 and fields[1].isdigit():
                    jobs = int(fields[2]) if len(fields) > 2 and fields[2].isdigit() else 1
                    rows[fields[0]] = (int(fields[1]), max(jobs, 1))
    except OSError:
        pass
    return rows


def read_peaks(root):
    """The peak KB each check name is expected to reach in this run: the live file wins over
    the committed one, and a peak measured with fewer ELISA_JOBS is scaled up."""
    rows = read_table(os.path.join(root, COMMITTED))
    rows.update(read_table(os.path.join(root, LIVE)))
    jobs = current_jobs()
    return {name: max(kilobytes, kilobytes * jobs // measured_jobs)
            for name, (kilobytes, measured_jobs) in rows.items()}


def expected_kb(name, peaks):
    if name in peaks:
        return peaks[name]
    shard = SHARD_NAME.match(name)
    if shard and shard["base"] in peaks:
        return peaks[shard["base"]]
    return UNMEASURED_KB


def process_trees(roots):
    """{root pid: (resident KB, pids)} of each root and every descendant, parents first."""
    try:
        listing = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,rss="], capture_output=True,
                                 text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return {}
    children, resident = {}, {}
    for line in listing.splitlines():
        fields = line.split()
        if len(fields) != 3 or not all(field.isdigit() for field in fields):
            continue
        pid, parent, kilobytes = (int(field) for field in fields)
        resident[pid] = kilobytes
        children.setdefault(parent, []).append(pid)
    trees = {}
    for root in roots:
        total, pids, pending = 0, [], [root]
        while pending:
            pid = pending.pop(0)
            total += resident.get(pid, 0)
            pids.append(pid)
            pending.extend(children.get(pid, ()))
        trees[root] = (total, pids)
    return trees


def stop_processes(pids):
    """Kill the processes, parents first, so none of them starts another."""
    for pid in pids:
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass


def meminfo_kb(field):
    """A /proc/meminfo figure in KB, or None where the host has no such file (macOS).
    ELISA_GATE_MEMINFO names another file in the same format, for the dispatcher's own check."""
    try:
        with open(os.environ.get("ELISA_GATE_MEMINFO", "/proc/meminfo")) as meminfo:
            for line in meminfo:
                if line.startswith(field + ":"):
                    return int(line.split()[1])
    except (OSError, ValueError, IndexError):
        pass
    return None


def write_peaks(root, measured):
    """Merge this run's measured peaks into the live file."""
    path = os.path.join(root, LIVE)
    rows = read_table(path)
    jobs = current_jobs()
    rows.update({name: (kilobytes, jobs) for name, kilobytes in measured.items()})
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = f"{path}.{os.getpid()}"
    with open(temporary, "w") as table:
        for name in sorted(rows):
            kilobytes, row_jobs = rows[name]
            table.write(f"{name}\t{kilobytes}\t{row_jobs}\n")
    os.replace(temporary, path)
