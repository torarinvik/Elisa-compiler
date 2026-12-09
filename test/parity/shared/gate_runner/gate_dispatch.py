"""Run the gate's checks on a pool of workers, longest first, within the host's memory.

gate_dispatch.py RESULT_DIR REPO_ROOT JOBS [MEMORY_KB]

RESULT_DIR/cmdlist holds one record per check (result directory, name, command words).
Every check is one pool job, and at most JOBS run at once. Jobs start in order of their
last measured time, longest first, so the long poles never wait behind short checks while
the pool drains; a job never measured keeps its place in the list after every job measured
longer than UNMEASURED_SECONDS.

MEMORY_KB, when given, is the memory the checks may use together. A job starts only while
its expected peak and those of the running jobs fit in it (gate_check_memory.py); a running
job counts the larger of its expected peak and the peak it has reached. When the longest
waiting job does not fit, it gets a start time: when enough running jobs are expected to have
ended, by their recorded times, to free its memory. A shorter job may start before it only if
it fits now and either ends by that time or leaves the blocked job its memory then, so short
jobs fill the host without delaying the long pole. A job too large to fit even alone starts
when nothing else runs. The peak every job reached is recorded as it ends, for the next run.

While the shared reporter (build/parse_report) is still being built, ELISA_GATE_REPORTER_STATUS
names the file its build writes its exit status to. Until that file exists, only checks whose
script says it never uses the reporter (`# gate-reporter: none`, or `# gate-product: none`)
start, on one worker fewer, since the build is itself a job; the rest wait for it. When the build fails, the waiting checks never start and the
dispatcher exits with REPORTER_FAILED, so run_all.sh reports the build's error.

Estimates can be wrong, and one compile that keeps allocating can take a host's memory in
seconds. On a host that reports its available memory (Linux), when that falls below
LOW_MEMORY_FRACTION of the total, the job started last is stopped, its processes killed, and
queued again expecting the peak it had reached; the jobs that keep running then have the
memory to finish. A job is stopped at most STOPS_PER_JOB times, and the only running job
never is.
"""
import os
import subprocess
import sys
import time

from gate_check_memory import SHARD_NAME, expected_kb, meminfo_kb, process_trees, read_peaks, stop_processes, write_peaks

UNMEASURED_SECONDS = 60
SAMPLE_SECONDS = 0.5
LOW_MEMORY_FRACTION = 0.08
STOPS_PER_JOB = 3
# The exit status when the shared reporter could not be built.
REPORTER_FAILED = 2
# A script that says, on a line of its own, that it never uses the shared reporter.
REPORTER_FREE_MARKS = ("# gate-reporter: none", "# gate-product: none")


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


def reporter_free(command):
    """Whether the check's script, its first `.sh` word other than the shard runner, says it
    never uses the shared reporter."""
    script = next((word for word in command
                   if word.endswith(".sh") and os.path.basename(word) != "run_shard.sh"), None)
    try:
        with open(script) as lines:
            return any(line.rstrip("\n") in REPORTER_FREE_MARKS for line in lines)
    except (OSError, TypeError, UnicodeDecodeError):
        return False


class ReporterBuild:
    """The shared reporter's build, while run_all.sh runs it beside the checks."""

    def __init__(self, status_path):
        self.status_path = status_path
        self.status = None if status_path else 0

    def poll(self):
        """The build's exit status once it has ended, else None."""
        if self.status is None and os.path.exists(self.status_path):
            with open(self.status_path) as status:
                text = status.read().strip()
            self.status = int(text) if text.isdigit() else 1
        return self.status


class Job:
    """One check: its command words, what it is expected to take, and its run so far."""

    def __init__(self, args, seconds, kilobytes):
        self.args = args
        self.name = args[1] if len(args) > 1 else ""
        self.seconds = seconds
        self.expected_kb = kilobytes
        self.needs_reporter = not reporter_free(args[2:])
        self.process = None
        self.peak_kb = 0
        self.started = 0.0
        self.stops = 0

    def start(self, root):
        self.process = subprocess.Popen(["bash", os.path.join(root, "test/parity/run_all.sh"), "--exec-one", *self.args])
        self.started = time.monotonic()

    def stop_and_requeue(self, pids):
        """Kill this job's processes and make it wait for the memory it reached."""
        stop_processes(pids)
        self.process.wait()
        self.expected_kb = self.reserved_kb()
        self.process, self.peak_kb, self.stops = None, 0, self.stops + 1

    def reserved_kb(self):
        return max(self.expected_kb, self.peak_kb)

    def expected_end(self, now):
        """When this running job should end by its recorded time; a job past it, soon."""
        return max(self.started + self.seconds, now + SAMPLE_SECONDS)


def pool_jobs(result_dir, times, peaks):
    """A Job for every check record, in list order."""
    blob = open(os.path.join(result_dir, "cmdlist"), "rb").read()
    jobs = []
    for record in (r for r in blob.split(b"\0\0") if r.strip(b"\0")):
        args = [field.decode() for field in record.split(b"\0") if field != b""]
        name = args[1] if len(args) > 1 else ""
        jobs.append(Job(args, expected_seconds(name, times), expected_kb(name, peaks)))
    return jobs


def blocked_start(blocked, running, memory_kb, now):
    """When the job that does not fit can start, and the memory spare beside it then."""
    free_kb = memory_kb - sum(job.reserved_kb() for job in running)
    for job in sorted(running, key=lambda candidate: candidate.expected_end(now)):
        free_kb += job.reserved_kb()
        if free_kb >= blocked.expected_kb:
            return job.expected_end(now), free_kb - blocked.expected_kb
    return max(job.expected_end(now) for job in running), 0


def admit(root, pending, running, workers, memory_kb, reporter_status):
    """Start the waiting jobs that fit, longest first, backfilling around the first that does not.
    A job that needs the shared reporter waits until its build has succeeded (reporter_status
    0), and while the build runs (reporter_status None) it holds one of the workers."""
    now = time.monotonic()
    in_use = sum(job.reserved_kb() for job in running)
    blocked = None
    free_workers = max(1, workers - 1) if reporter_status is None else workers
    for job in list(pending):
        if len(running) >= free_workers:
            return
        if job.needs_reporter and reporter_status != 0:
            continue
        fits = memory_kb is None or in_use + job.expected_kb <= memory_kb
        if blocked is None and not fits and running:
            blocked = blocked_start(job, running, memory_kb, now)
            continue
        if blocked is not None:
            start_time, spare_kb = blocked
            ends_in_time = now + job.seconds <= start_time
            if not fits or not (ends_in_time or job.expected_kb <= spare_kb):
                continue
            if not ends_in_time:
                blocked = (start_time, spare_kb - job.expected_kb)
        job.start(root)
        running.append(job)
        pending.remove(job)
        in_use += job.expected_kb


def relieve_memory(pending, running, trees, low_memory_kb):
    """Stop the job started last while the host's available memory is below low_memory_kb."""
    available_kb = meminfo_kb("MemAvailable") if low_memory_kb else None
    if available_kb is None or available_kb >= low_memory_kb:
        return
    stoppable = [job for job in running if job.stops < STOPS_PER_JOB]
    if len(running) < 2 or not stoppable:
        return
    job = max(stoppable, key=lambda candidate: candidate.started)
    reached_kb = job.reserved_kb()
    job.stop_and_requeue(trees.get(job.process.pid, (0, [job.process.pid]))[1])
    running.remove(job)
    pending.append(job)
    pending.sort(key=lambda waiting: -waiting.seconds)
    print(f"dispatch: {available_kb // 1048576} GB of memory left; stopped {job.name!r} "
          f"at {reached_kb // 1048576} GB to run it again later", file=sys.stderr)


def main():
    restore_linker_environment()
    result_dir, root, workers = sys.argv[1], sys.argv[2], int(sys.argv[3])
    memory_kb = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4].isdigit() else None
    jobs = pool_jobs(result_dir, read_timings(root), read_peaks(root))
    for job in jobs:
        if len(job.args) < 3:
            print("parity dispatcher: invalid check record", file=sys.stderr)
            return 1
    # sorted() is stable, so checks with equal times keep the order run_all.sh listed them in.
    pending = sorted(jobs, key=lambda job: -job.seconds)
    running, statuses, busiest_kb = [], [], 0
    reporter = ReporterBuild(os.environ.get("ELISA_GATE_REPORTER_STATUS"))
    total_kb = meminfo_kb("MemTotal")
    low_memory_kb = int(total_kb * LOW_MEMORY_FRACTION) if total_kb else None
    while pending or running:
        for job in [job for job in running if job.process.poll() is not None]:
            running.remove(job)
            statuses.append(job.process.returncode)
            if job.peak_kb:
                write_peaks(root, {job.name: job.peak_kb})
            if job.process.returncode:
                print(f"parity dispatcher: worker {job.name!r} exited {job.process.returncode}", file=sys.stderr)
        reporter_status = reporter.poll()
        if reporter_status:
            waiting = [job for job in pending if job.needs_reporter]
            pending = [job for job in pending if not job.needs_reporter]
            if waiting:
                print(f"parity dispatcher: the shared reporter did not build; "
                      f"{len(waiting)} checks that use it did not start", file=sys.stderr)
        admit(root, pending, running, workers, memory_kb, reporter_status)
        if not running and pending:
            time.sleep(SAMPLE_SECONDS)
        if running:
            time.sleep(SAMPLE_SECONDS)
            trees = process_trees([job.process.pid for job in running])
            for job in running:
                job.peak_kb = max(job.peak_kb, trees.get(job.process.pid, (0, []))[0])
            busiest_kb = max(busiest_kb, sum(kilobytes for kilobytes, _ in trees.values()))
            relieve_memory(pending, running, trees, low_memory_kb)
    if memory_kb is not None:
        print(f"dispatch: checks used at most {busiest_kb // 1048576} GB together "
              f"of the {memory_kb // 1048576} GB allowed")
    if reporter.poll():
        return REPORTER_FAILED
    return 1 if any(statuses) else 0


if __name__ == "__main__":
    sys.exit(main())
