"""The audit's analysis of the source tree, kept between runs.

Parsing every definition under src/ and analysing its effects is most of the audit's time, and
the generator's round-trip test and `--check` both need that analysis. It depends only on the
Elisa sources the audit reads, on the audit's own code and on the Python that runs it, so it is
stored in build/semantic-parallel-audit/ under a key over all three and reused while the key
still matches. Any edit under src/ changes the key.
"""
import hashlib
import os
import pickle
import sys

# Raise when the stored form changes.
CACHE_VERSION = "1"
AUDIT_FOLDER = os.path.dirname(os.path.abspath(__file__))


def tree_analysis(_services):
    """analyze() over parse_functions() of the source tree, from the store when it is current."""
    key = tree_key(_services)
    store = os.path.join(_services['ROOT'], "build", "semantic-parallel-audit", "analysis.pickle")
    try:
        with open(store, "rb") as stream:
            stored_key, info = pickle.load(stream)
        if stored_key == key:
            return info
    except (OSError, EOFError, pickle.UnpicklingError, ValueError, TypeError):
        pass
    info = _services['analyze'](*_services['parse_functions']())
    os.makedirs(os.path.dirname(store), exist_ok=True)
    temporary = f"{store}.{os.getpid()}.tmp"
    with open(temporary, "wb") as stream:
        pickle.dump((key, info), stream, protocol=pickle.HIGHEST_PROTOCOL)
    os.replace(temporary, store)
    return info


def tree_key(_services):
    """A digest of everything the tree analysis depends on."""
    digest = hashlib.sha256(f"{CACHE_VERSION}\0{sys.version}\0".encode())
    audit_sources = (os.path.join(AUDIT_FOLDER, name) for name in os.listdir(AUDIT_FOLDER) if name.endswith(".py"))
    # The standard library's __cast__ hooks decide which conversions are built-in.
    standard_library = os.path.join(_services['ROOT'], "elisacore_std")
    standard_sources = (os.path.join(directory, name) for directory, _dirs, files in os.walk(standard_library) for name in files if name.endswith(".elisa"))
    for path in sorted(_services['elisa_files']()) + sorted(standard_sources) + sorted(audit_sources):
        digest.update(os.path.relpath(path, _services['ROOT']).encode() + b"\0")
        with open(path, "rb") as stream:
            digest.update(hashlib.sha256(stream.read()).digest())
    return digest.hexdigest()
