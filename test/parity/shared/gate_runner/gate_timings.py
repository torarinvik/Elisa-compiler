"""Merge the times of a run into a table: gate_timings.py TABLE RUN [--least].

TABLE holds `name<TAB>seconds`, RUN `seconds<TAB>name`. A check of 0 s came from a cache, which
measures nothing, so it keeps its time. With --least a check keeps the shortest time it ever
took. The table that decides which checks are left out as too slow is kept so: other work on
the machine can only make a check look slower, and one that is left out is not measured again.
"""
import os
import sys

table, run = sys.argv[1], sys.argv[2]
least = "--least" in sys.argv[3:]
times: dict = {}
for path in (table, run):
    try:
        rows = [line.rstrip("\n").split("\t", 1) for line in open(path) if "\t" in line and not line.startswith("#")]
    except OSError:
        continue
    for first, second in rows:
        name, seconds = (first, second) if path == table else (second, first)
        if path == run and name in times:
            if seconds == "0" or least and int(seconds) > int(times[name]):
                continue
        times[name] = seconds
with open(table + ".tmp", "w") as merged:
    for name in sorted(times):
        merged.write(f"{name}\t{times[name]}\n")
os.replace(table + ".tmp", table)
