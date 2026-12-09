"""Stored Stage0 answers for a caller that is itself Python, without starting tools/s0cache.

A check that asks Stage0 about hundreds of files through tools/s0cache starts a Python
interpreter for each answer, and that start costs several times the lookup. answer() gives the
stored answer the command would give, from this process: it reads this process's environment
and working directory, as the command would inherit them, writes an -o artifact as the command
writes it, and records the hit in ELISA_S0_CACHE_STATS. When the command has to run (a miss, or
a call the cache does not answer) it returns None, and the caller runs the command as before.
"""
import importlib.machinery
import importlib.util
import os
import sys

TOOLS = os.path.dirname(os.path.abspath(__file__))
_cache = None


def cache_module():
    """tools/s0cache, loaded once as a module; its helpers import from this folder."""
    global _cache
    if _cache is None:
        if TOOLS not in sys.path:
            sys.path.insert(0, TOOLS)
        loader = importlib.machinery.SourceFileLoader("s0cache", os.path.join(TOOLS, "s0cache"))
        module = importlib.util.module_from_spec(importlib.util.spec_from_loader("s0cache", loader))
        loader.exec_module(module)
        _cache = module
    return _cache


def serves(command):
    """Whether COMMAND, the path a check runs as Stage0, is this folder's s0cache."""
    return os.path.abspath(command) == os.path.join(TOOLS, "s0cache")


def answer(argv):
    """(exit status, stdout bytes, stderr bytes) that `s0cache ARGV` would give from its store,
    or None when the command has to run."""
    real = os.environ.get("ELISA_S0_REAL")
    if not real or not os.access(real, os.X_OK) or os.environ.get("ELISA_S0_CACHE", "1") == "0":
        return None
    cache = cache_module()
    try:
        request = cache.cache_request(real, list(argv))
    except cache.Uncacheable:
        return None
    stored = cache.stored_answer(request)
    if stored is None:
        return None
    rc, out, err, artifact = stored
    if artifact is not None:
        try:
            with open(request[1], "wb") as f:
                f.write(artifact)
        except OSError:
            return None
    cache.mark_used(request[5])
    cache.stat_line("hit", request[0])
    return rc, out, err
