#!/usr/bin/env python3
"""Robustness sweep: a compiler must DIAGNOSE malformed input, never crash on it.

Every other harness in this repo feeds stage1 programs stage0 can build. Nothing asked what
happens on garbage — and the answer was a SIGTRAP inside LLVM's DataLayout, from IR the
verifier rejects (`store void <badref>`), on a program stage0 answers with one clean line.

Method: mutate real sources (truncate, delete a span, flip a byte to a structural character,
duplicate a span) with a FIXED seed, compile each with stage1, and require an ordinary exit.
Exit codes 0..2 are all fine — 0 compiled, 1 diagnosed, 2 declined; a negative code (a signal)
or anything above 2 is a crash. The mutants are not valid programs, so nothing here compares
ANSWERS; that is the differential suite's job.

A mutant that COMPILES gets a second look: its IR is emitted and run through `opt -passes=verify`.
That is where the remaining defects of this class live — the frontend accepted the program, so
the backend emitted something for a shape nobody wrote on purpose, and invalid IR that happens
NOT to crash is otherwise invisible (the object path tolerates it; see llvm_verifier_smoke.sh).
It found `ret ptr` from an `-> i64` function, from returning a `fn` value that stage0 rejects
outright.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os, random, shutil, signal, subprocess, sys, tempfile

ROOT = os.environ["REPO_ROOT"]
sys.path.insert(0, os.path.join(ROOT, "scripts", "host_environment"))
import elisa_platform
WRAP = os.path.join(ROOT, "scripts/elisac_stage1.sh")
MUTANTS_PER_SEED = int(os.environ.get("FUZZ_MUTANTS_PER_SEED", "4"))
random.seed(int(os.environ.get("FUZZ_SEED", "20260806")))

# Programs that CRASHED stage1 before this check existed. Kept explicitly so a regression is
# named rather than left to the random sweep to rediscover.
REGRESSIONS = [
    # An extra name inside an export parameter must be diagnosed before lowering.
    ("malformed_export_parameter", "def target(first: mutable darray[i64]&) -> void:\n    pass\nexport fn exposed(first: mutable dart: mutable darray[i64]&) -> void = target\n"),
    ("void_call_into_vardecl", "def compute()\n\ndef f() -> void:\n    x: i64 = compute()\n"),
    ("void_call_into_return", "def compute()\n\ndef f() -> i64:\n    return compute()\n"),
    ("void_call_into_push", "def compute()\n\ndef f() -> void:\n    xs: mutable darray[i64] = []\n    xs.push(compute())\n"),
    ("malformed_signature_then_call", "def compute() -rn 5\n\ndef f() -> void:\n    x: i64 = compute()\n"),
    # Non-IDENTIFIER junk after the def name: the signature-tail guard only caught Ident
    # heads, so `def f 9 -> 3` was consumed whole by parse_signature_clauses with no
    # diagnostic, became a phantom declaration-only `f`, and the later genuine `def f`
    # made a duplicate whose call site crashed the backend (found by the random sweep as
    # stepped_range_for.elisa#2).
    ("junk_signature_then_duplicate", "def g() -> i64:\n    return 1\ndef f 9 -> 3\ndef f() -> i64:\n    return 2\ndef main() -> i64:\n    return g() + f()\n"),
    # Not a crash — INVALID IR that the object path tolerated: `ret ptr` from an `-> i64`
    # function. stage0 says "return type expects i64, got fn(i64) -> i64".
    ("fn_value_returned_as_scalar", "def apply(f: fn(i64) -> i64, n: i64) -> i64:\n    return f\n"),
    # A typed local in an assert must be rejected as non-bool before codegen. Without the
    # local-type-aware contract check, stage1 emitted `br i64` and LLVM rejected the IR.
    ("nonbool_assert_local", "def main() -> i64:\n    n: i64 = 1\n    assert n\n    return 0\n"),
    # A left-nested `1 + 1 + 1 + ...` chain (adversarial, not anything real code writes) SIGSEGV'd
    # the backend: `expression_type` (codegen_scope.elisa) re-walked the whole remaining left
    # spine from scratch at EVERY one of the N levels of the emitter's own recursion into
    # `binary_left` — O(N^2) time, and the combined recursion depth also exceeded the default
    # ~8MB native stack. stage0 (and gen0 unoptimized) compile this instantly. The backend's
    # type walk is capped at 200, and the parser now refuses more than 2000 continuations at
    # one precedence level before codegen. The 512MB product stack remains defense in depth
    # for other deeply nested, valid shapes. 5000 is comfortably past the old crash threshold
    # while keeping this regression's own runtime short.
    ("deep_left_binary_chain", "def main() -> i64:\n    return " + "1" + " + 1" * 5000 + "\n"),
    # A chain of just 30 nested `not`s hung the compiler indefinitely (confirmed exponential:
    # n=25 took 0.7s, n=30 did not finish in 15s). Root cause: check_double_negation.elisa's
    # `walk_double_negation_expression` called itself on the SAME `operand` TWICE in the
    # `Expr.Unary` case — once before its own diagnostic checks, once again after — so a chain
    # of N nested unaries cost T(n) = 2*T(n-1) + O(1) = O(2^n). stage0 accepts arbitrarily deep
    # `not` chains instantly. Fixed by deleting the redundant second walk. 100 is comfortably
    # past the point that used to hang (n=30) while keeping this regression's own runtime short.
    ("deep_not_chain", "def main() -> i64:\n    b: bool = " + "not " * 100 + "true\n    return 0 if b else 1\n"),
    # A mutator changed the valid `recover(count: mutable i64&)` parameter to
    # `recover(count: mutable&)`. Stage0 rejects the missing pointee type; stage1 must
    # reject the same cast-marker placeholder before backend type lowering can trap.
    ("malformed_mutable_ref_annotation", open(os.path.join(ROOT, "test/repro/error_handling/try_expressions/try_void_recovery_paths.elisa")).read().replace("def recover(count: mutable i64&)", "def recover(count: mutable&)")),
    # A host object of a program that calls an NVIDIA GPU's intrinsic: LLVM's code generator
    # aborted the compiler on `llvm.nvvm.read.ptx.sreg.ntid.x` ("Cannot select"), found by the
    # random sweep as ptx_kernel.elisa#3. The driver now refuses intrinsics of another target.
    ("gpu_intrinsic_in_host_object", "@intrinsic(\"llvm.nvvm.read.ptx.sreg.ntid.x\")\nextern threads_per_block() -> i32\n\ndef main() -> i64:\n    return threads_per_block().i64()\n"),
    # A malformed extern return marker (`-> &?`) used to survive the Stage1 parser as a
    # void-looking extern.  A later call then asked LLVM for the ABI alignment of an invalid
    # return type and trapped in DataLayout::getABITypeAlign.  Stage1 must reject the header
    # normally, just as Stage0 does, without reaching backend codegen.
    ("malformed_extern_pointer_return", "struct SDL_Window:\n    opaque: u8\n\n@link_name(\"sdlWindow\")\nextern sdlWindow: mutable SDL_Window&?\n\nglobal mutable sdlWindow: SDL_Window&? = zeroed\n\nextern SDL_CreateWindow(title: u8&?, w: i32, h: i32, flags: u64) -> &?\n\ndef main() -> i64:\n    return 0\n"),
]

OPT = os.environ.get("ELISA_LLVM_OPT") or os.path.join(elisa_platform.LLVM_BIN_DIR, "opt")

def run_bounded(args, timeout, stdout, stderr):
    """Run one compiler/tool process and kill its entire process group on timeout.

    The stage1 wrapper supervises a native child. `subprocess.run(..., timeout=...)` only
    kills the wrapper shell, leaving that child orphaned; a retry then ran concurrently with
    the first attempt and raced on the same output path. A new session makes the timeout
    boundary cover the wrapper and every descendant, so every retry is independent.
    """
    process = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                               start_new_session=True)
    try:
        output, error = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.communicate()
        raise
    return subprocess.CompletedProcess(args, process.returncode, output, error)

def compile_rc(path, work):
    # A genuine HANG must come back as an ordinary (abnormal) return code, not an uncaught
    # TimeoutExpired — an uncaught exception here crashes this script instead of reporting the
    # hang as a failure, which is worse than useless for a harness whose whole job is "never
    # let a hang go undetected" (see the module docstring). -9 mimics a killed-by-signal exit
    # so `abnormal()` (rc < 0 or rc > 2) flags it exactly like a crash would.
    #
    # But an EXPIRED BUDGET is not a crash, and inside the gate this budget is shared with
    # hundreds of sibling compiles: `deep_left_binary_chain` — a deliberately deep program —
    # passed 120 s under load and was reported as `CRASH rc=-9`, failing the whole check on a
    # host where it compiles fine alone. Retry once, much wider, before believing it.
    budget = int(os.environ.get("ELISA_MALFORMED_TIMEOUT", "120"))
    for attempt in (budget, budget * int(os.environ.get("ELISA_TIMEOUT_ESCALATE", "6"))):
        try:
            r = run_bounded(["bash", WRAP, "-o", os.path.join(work, "out.o"), path], attempt,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return r.returncode
        except subprocess.TimeoutExpired:
            continue
    return -9

def invalid_ir(path, work):
    """None when the IR verifies; otherwise explain why it could not be verified."""
    if not os.path.isfile(OPT) or not os.access(OPT, os.X_OK):
        return f"LLVM verifier is unavailable: {OPT}"
    ll = os.path.join(work, "out.ll")
    # Retry an expired emission with the wider budget used by compile_rc. A missing result
    # is a verification failure, not evidence that the generated IR is valid.
    budget = int(os.environ.get("ELISA_MALFORMED_TIMEOUT", "120"))
    r = None
    for attempt in (budget, budget * int(os.environ.get("ELISA_TIMEOUT_ESCALATE", "6"))):
        try:
            os.unlink(ll)
        except FileNotFoundError:
            pass
        try:
            r = run_bounded(["bash", WRAP, "-emit", "llvm", "-o", ll, path], attempt,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            break
        except subprocess.TimeoutExpired:
            continue
    if r is None:
        return "LLVM emission timed out after both attempts"
    if r.returncode != 0:
        return f"LLVM emission exited {r.returncode} after object compilation succeeded"
    if not os.path.isfile(ll):
        return "LLVM emission succeeded without writing an IR file"
    try:
        v = run_bounded([OPT, "-passes=verify", "-disable-output", ll], budget,
                        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    except subprocess.TimeoutExpired:
        return "LLVM verification timed out"
    if v.returncode == 0:
        return None
    lines = v.stderr.decode().splitlines()
    return lines[0] if lines else "invalid IR"

def abnormal(rc):
    return rc < 0 or rc > 2

def mutate(data):
    b = bytearray(data)
    if not b:
        return bytes(b)
    kind = random.randrange(4)
    if kind == 0:
        b = b[:random.randrange(1, len(b))]
    elif kind == 1:
        i = random.randrange(len(b)); j = min(len(b), i + random.randrange(1, 40))
        del b[i:j]
    elif kind == 2:
        i = random.randrange(len(b)); b[i] = ord(random.choice("():,[]{}\t \n|<-="))
    else:
        i = random.randrange(len(b)); j = min(len(b), i + random.randrange(1, 30))
        b[i:i] = b[i:j]
    return bytes(b)

def check_case(case):
    index, name, data, work = case
    directory = Path(work) / str(index)
    directory.mkdir()
    source = directory / "m.elisa"
    source.write_bytes(data)
    rc = compile_rc(str(source), str(directory))
    failure = name if abnormal(rc) else None
    if rc == 0:
        bad = invalid_ir(str(source), str(directory))
        if bad:
            failure = f"{name} [IR verification] {bad}"
    if failure:
        print(f"  FAIL rc={rc}  {failure} -> {source}", flush=True)
        return True
    shutil.rmtree(directory)
    return False


COMPILER_SOURCES = Path(ROOT, "src").resolve()

def includes_compiler_sources(seed, data):
    """Whether the program includes the compiler's own sources to test its internals.

    Its mutants leave those sources whole and mutate only the program's own lines, as the
    mutants of every other program do, yet each would compile the compiler's semantic module
    again: half a minute and several gigabytes per mutant, where other mutants take a fraction
    of a second."""
    for line in data.decode(errors="replace").splitlines():
        if line.startswith('include "'):
            target = (seed.parent / line.split('"')[1]).resolve()
            if COMPILER_SOURCES in target.parents:
                return True
    return False


def gate_shard():
    """The gate splits this sweep into shards that run as separate checks. ELISA_GATE_SHARD is
    "K/N" (K counts from 1): shard K checks every N-th program starting at the K-th, after the
    whole corpus is generated, so every mutant keeps its label and bytes in every shard."""
    shard = os.environ.get("ELISA_GATE_SHARD", "1/1")
    number, _, count = shard.partition("/")
    if not (number.isdigit() and count.isdigit() and 1 <= int(number) <= int(count)):
        raise SystemExit(f"malformed_input_fuzz: ELISA_GATE_SHARD must be K/N with 1 <= K <= N, got {shard!r}")
    return int(number), int(count)

def main():
    work = tempfile.mkdtemp()
    cases = [(name, text.encode()) for name, text in REGRESSIONS]
    # Generate the complete corpus in seed order before dispatching. Scheduling
    # must never change which bytes a given mutant label denotes.
    # test/repro keeps its regression programs in topic folders, beside the suites of
    # borrow_and_escape_suites/ (see test/repro/regression_programs.sh), and the diagnostics
    # fixtures sit in topic folders too. Sorting each set by file name keeps the seed order,
    # and so every mutant label, as it was when each set was a single folder.
    regression_programs = sorted((seed for seed in (Path(ROOT) / "test/repro").rglob("*.elisa")
                                  if "borrow_and_escape_suites" not in seed.parts), key=lambda seed: seed.name)
    diagnostics = sorted((Path(ROOT) / "test/fixtures/diagnostics").rglob("*.elisa"), key=lambda seed: seed.name)
    for seed in regression_programs + diagnostics:
        data = seed.read_bytes()
        mutants = [(f"{seed.name}#{index}", mutate(data)) for index in range(MUTANTS_PER_SEED)]
        # The mutants of a program that includes the compiler's sources are drawn, so every
        # other label keeps its bytes, but not checked.
        if not includes_compiler_sources(seed, data):
            cases.extend(mutants)
    shard_number, shard_count = gate_shard()
    jobs = max(1, int(os.environ.get("ELISA_MALFORMED_JOBS") or os.environ.get("ELISA_JOBS") or "1"))
    items = ((index, name, data, work) for index, (name, data) in enumerate(cases)
             if index % shard_count == shard_number - 1)
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        failures = sum(pool.map(check_case, items))
    if not failures:
        Path(work).rmdir()
    checked = len(range(shard_number - 1, len(cases), shard_count))
    shard = f" (shard {shard_number}/{shard_count} of {len(cases)})" if shard_count > 1 else ""
    print(f"malformed input: {checked} programs{shard}, {failures} abnormal exits or IR verification failures")
    return 1 if failures else 0

if __name__ == "__main__":
    sys.exit(main())
