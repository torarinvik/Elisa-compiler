#!/usr/bin/env python3
"""Regression for fail-closed scheduling of stale append-only pass IDs."""
import re
import sys
import unittest
from pathlib import Path

# The audit modules live one folder up, in scripts/semantic_parallel_audit/.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import semantic_parallel_gen as audit

ROOT = Path(__file__).resolve().parents[3]
PASSES = ROOT / 'src/semantic/semantic_parallel_passes.elisa'
# Checks that write to the shared table or read what earlier checks have said, by name: a
# check gets another number when one is added before it.
UNSAFE = {
    'check_catch_arm_variant', 'check_errorset_param_inference', 'check_static_assert',
    'check_static_error', 'check_static_eval', 'check_static_call_context',
    'check_catch_param_binder', 'check_static_runtime_stmt', 'check_static_def_recursion',
}
# Checks that only add messages, though each stands beside others that do not, or once did not.
ELIGIBLE = {'check_infinite_loop', 'check_import_conflict', 'check_set_membership_element'}


def pass_ids(names):
    dispatch = re.findall(r'<- (check_\w+)\(.*\) if pass_id == (\d+)', PASSES.read_text())
    ids = {name: int(number) for name, number in dispatch if name in names}
    missing = names - ids.keys()
    if missing:
        raise AssertionError(f'checks without a number: {sorted(missing)}')
    return set(ids.values())


def read_gate_ids(source):
    start = source.index(audit.PARALLEL_GATE_BEGIN)
    end = source.index(audit.PARALLEL_GATE_END, start)
    block = source[start:end]
    ids = set()
    for line in block.splitlines():
        span = re.fullmatch(r'\s*return true if pass_id >= (\d+) and pass_id <= (\d+)', line)
        singleton = re.fullmatch(r'\s*return true if pass_id == (\d+)', line)
        prefix = re.fullmatch(r'\s*return true if pass_id <= (\d+)', line)
        if span:
            ids.update(range(int(span[1]), int(span[2]) + 1))
        elif singleton:
            ids.add(int(singleton[1]))
        elif prefix:
            ids.update(range(int(prefix[1]) + 1))
        elif 'return true' in line:
            raise AssertionError('unrecognized gate clause: ' + line)
    return ids


class ParallelGateRegression(unittest.TestCase):
    def test_unsafe_ids_decline_and_neighbors_remain_eligible(self):
        source = PASSES.read_text()
        unsafe = pass_ids(UNSAFE)
        ids = read_gate_ids(source)
        self.assertFalse(ids & unsafe, f'unsafe IDs admitted: {sorted(ids & unsafe)}')
        self.assertLessEqual(pass_ids(ELIGIBLE), ids)
        self.assertEqual(audit.parallel_safety_gate_errors(source, ids), [])

    def test_runtime_checks_whole_batch_before_worker_submission(self):
        runtime = (ROOT / 'src/semantic/semantic_parallel.elisa').read_text()
        self.assertEqual(audit.parallel_runtime_serial_guard_errors(runtime), [])
        pipeline = audit.read_pipeline_source(ROOT / 'src/semantic/semantic_api/full_pipeline.elisa')
        calls, errors = audit.par_run_calls(pipeline.splitlines())
        self.assertEqual(errors, [])
        unsafe = pass_ids(UNSAFE)
        for call in calls:
            if call["count"] > 1:
                self.assertFalse(set(range(call["start"], call["start"] + call["count"])) & unsafe)


if __name__ == '__main__':
    unittest.main()
