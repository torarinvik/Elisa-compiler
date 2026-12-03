#!/usr/bin/env python3
"""Wait until every named file exists.

    wait_for_files.py WORKING_DIRECTORY FILE...

Returns 0 once all the files exist. WORKING_DIRECTORY is the caller's private directory: when
it is gone the caller has given up, and the wait ends with status 1 instead of outliving it.
"""
import os
import sys
import time

POLL_SECONDS = 0.002


def wait_for_files(working_directory, files):
    """Whether every file came to exist while the working directory still did."""
    while not all(os.path.exists(file) for file in files):
        if not os.path.isdir(working_directory):
            return False
        time.sleep(POLL_SECONDS)
    return True


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    return 0 if wait_for_files(argv[1], argv[2:]) else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
