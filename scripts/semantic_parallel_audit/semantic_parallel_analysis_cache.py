"""The audit's analysis of the source tree, kept between runs.

Parsing every definition under src/ and analysing its effects is most of the audit's time, and
the generator's round-trip test and `--check` both need that analysis. It depends only on the
Elisa sources the audit reads, on the audit's own code and on the Python that runs it, so it is
stored in build/semantic-parallel-audit/ under a key over all three and reused while the key
still matches.

An edit under src/ changes that key, but usually only a few definitions' bodies. A definition's
effects depend on its own bodies and on what the whole program declares: every definition's
signature, the tables of globals, aliases and fields, and the standard library's cast hooks and
read-only methods. So each definition's effects are also stored, under a key over its bodies
and a digest of all of that, and only the definitions whose key changed are analysed again.
"""
import hashlib
import os
import pickle
import sys

# Raise when the stored form changes.
CACHE_VERSION = "2"
AUDIT_FOLDER = os.path.dirname(os.path.abspath(__file__))


def tree_analysis(_services):
    """analyze() over parse_functions() of the source tree, from the store when it is current."""
    key = tree_key(_services)
    folder = os.path.join(_services['ROOT'], "build", "semantic-parallel-audit")
    store = os.path.join(folder, "analysis.pickle")
    stored = _load(store)
    if stored is not None and stored[0] == key:
        return stored[1]
    info = definition_cached_analysis(_services, _services['parse_functions'](), os.path.join(folder, "definitions.pickle"))
    _save(store, (key, info))
    return info


def definition_cached_analysis(_services, parsed, store):
    """analyze(*PARSED), reusing each definition's effects stored in STORE while its key holds."""
    import semantic_parallel_effect_analysis as effects
    defs = parsed[0]
    shared = _shared_digest(_services, parsed)
    keys = {name: _definition_key(shared, name, bodies) for name, bodies in defs.items()}
    stored = _load(store) or {}
    missing = [name for name in defs if keys[name] not in stored]
    arguments = (_services, *parsed[:6], parsed[6] or {}, True)
    if missing:
        processes = effects.analysis_process_count(len(missing))
        analysed, _cast_nodes = (effects._analyze_in_processes(arguments, missing, processes) if processes > 1
                                 else effects._analyze_definitions(arguments, missing))
    else:
        analysed = {}
    info = {name: analysed[name] if name in analysed else stored[keys[name]] for name in defs}
    _save(store, {keys[name]: info[name] for name in defs})
    # User casts a call selects become their own nodes, analysed against the whole program.
    cast_candidates = defs.get("__cast__", ())
    cast_nodes = {callee: cast_candidates[int(callee.rsplit("@", 1)[1])]
                  for _writes, _reads, callees in info.values() for callee in sorted(callees)
                  if callee.startswith("__cast__@")}
    return effects._analyze_cast_nodes(arguments, info, cast_nodes)


def _definition_key(shared, name, bodies):
    digest = hashlib.sha256(shared)
    digest.update(name.encode() + b"\0" + repr([definition.get("body") for definition in bodies]).encode())
    return digest.hexdigest()


def _shared_digest(_services, parsed):
    """A digest of everything one definition's effects depend on besides its own bodies."""
    digest = hashlib.sha256(f"{CACHE_VERSION}\0{sys.version}\0".encode())
    for path in sorted(os.path.join(AUDIT_FOLDER, name) for name in os.listdir(AUDIT_FOLDER) if name.endswith(".py")):
        with open(path, "rb") as stream:
            digest.update(hashlib.sha256(stream.read()).digest())
    signatures = {name: [{field: value for field, value in definition.items() if field != "body"} for definition in bodies]
                  for name, bodies in parsed[0].items()}
    digest.update(repr(_canonical(signatures)).encode())
    digest.update(repr(_canonical(parsed[1:])).encode())
    digest.update(repr(_canonical(_services['cast_hook_target_types']())).encode())
    digest.update(repr(_canonical(_services['read_only_receiver_methods']())).encode())
    return digest.digest()


def _canonical(value):
    """VALUE with every set and dict in a fixed order, so its repr is stable."""
    if isinstance(value, dict):
        return sorted((repr(key), _canonical(item)) for key, item in value.items())
    if isinstance(value, (set, frozenset)):
        return sorted(repr(_canonical(item)) for item in value)
    if isinstance(value, (list, tuple)):
        return [_canonical(item) for item in value]
    return value


def _load(path):
    try:
        with open(path, "rb") as stream:
            return pickle.load(stream)
    except (OSError, EOFError, pickle.UnpicklingError, ValueError, TypeError, AttributeError):
        return None


def _save(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = f"{path}.{os.getpid()}.tmp"
    with open(temporary, "wb") as stream:
        pickle.dump(value, stream, protocol=pickle.HIGHEST_PROTOCOL)
    os.replace(temporary, path)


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
