# Remote gate hosts

Local compute is the default. No Vast instance is required or assumed available.
Use the local Stage1 wrapper and parity gates, coordinating seeds with other agents.
These optional remote tools require an explicitly configured, currently verified host.

    cp tools/remote/hosts.local.sample tools/remote/hosts.local   # then edit: alias port user@host
    tools/remote/setup_host.sh linux-gate                              # toolchain, idempotent (~1 min)
    tools/remote/remote_gate.sh --host linux-gate <rev> gen3 diag internal escape backend
    tools/remote/remote_gate.sh --host linux-gate WORKTREE full           # the whole gate, uncommitted edits included
    tools/remote/hosts_status.sh                                  # load / disk / runs per host

| file | role |
|---|---|
| `setup_host.sh` | latest stable LLVM from apt.llvm.org (or an explicit LLVM config/major), the z3 5.4.1 release binary, Go 1.27.4, Node 26.14.0 (the WebAssembly checks run under it) and ripgrep 16.0.0 (many checks search sources with it) (each download checked against its pinned SHA-256 digest), the clang shim |
| `remote_gate.sh` | ships committed trees (`git archive`), builds stage0 per rev, seeds per (s1, s0, seed kind), runs gates in parallel, prints a summary, then compares each suite with the host's baseline in `build/remote-runs/baselines/` and fails only on a new failure (`ELISA_REMOTE_ACCEPT=1` moves the baseline) |
| `gate_body.sh` | the host half of `remote_gate.sh` (shipped on every run) |
| `host_invalid.txt` | `<gate> <row>` rows the host cannot honour: reported SKIP-HOST, not FAIL |
| `hosts.sh`, `hosts.local(.sample)` | host registry; `hosts.local` is gitignored because addresses are ephemeral |
| `hosts_status.sh` | quick health of every host |

The differential fuzzers that use the same host layout are in `tools/fuzz/`: `fuzz.py`
mutates fixtures (verdict oracle); `gen_progs.py` + `difffuzz.py` generate VALID programs and
compare the RUNTIME output of both compilers' products (`diffmin.py` minimizes a finding,
`cmp.sh` probes one file by hand).

## Rules the scripts encode

- **Shared boxes.** Everything lives in `/root/elisa` (`bin/` with the shim, z3, node, rg and
  llvm-config; `go/`; `node/`; `src/s0-<rev>`, `src/s1-<rev>`; `seed/<s1>-<s0>-llvm-<version><opt>`; `runs/<id>`;
  `cache/`). Nothing touches `/usr/local/bin`, the default `clang`, update-alternatives or a
  global PATH; our toolchain is on PATH only inside our scripts.
- **z3 >= 5.** apt's 4.8.12 makes contract-bearing compiles ~25x slower; the gate refuses it.
- **Linux host flags.** `ELISA_HOST_LINUX=1 ELISA_HOST_X86_64=1`, `ulimit -s unlimited`.
- **Every verdict names a commit.** `--s1-repo` may be any worktree (they share the object
  db). A revision of `WORKTREE` (for the compiler, or `--s0-rev WORKTREE` for Stage0) ships
  the checkout as it is on disk: a snapshot commit of its working tree, uncommitted edits and
  untracked files included, made in a private index without touching the checkout. The same
  edits on the same parent give the same commit, so the host reuses its Stage0 build and seed.
- **Stage0 is built by its own recipe** (`compiler/scripts/stage0_provenance.py`, as
  `make build` and the parity gate build it), which writes the provenance receipt the gate's
  freshness guard checks. The recipe refuses `GOFLAGS`, so the host scripts never set it.
- **Suites run the whole gate.** `full`, `quick`, `profile:NAME` and `only:GLOB,GLOB...` run
  `test/parity/run_all.sh` under that profile in `/root/elisa/work/<s0>-llvm-<version><opt>`,
  a tree whose path stays the same from run to run, one suite at a time per key. The Stage0
  answers cached in `/root/elisa/cache/s0cache` are keyed by the paths they were asked about,
  so the stable path lets a later run reuse them; the work tree also keeps the gate's result
  cache and measured check times. The pool is what memory allows, at most the host's share;
  `run_all.sh` gives each check its share of the remaining cores and splits each sweep into
  more shards on a wide pool.
- **Fast seeds by default.** `--seed fast` builds the compiler under test at -O2 with each
  object emission process optimising its own functions, as `elisac_stage1.sh --rebuild` does,
  so the seed uses the host's cores instead of one; the compiler it builds runs slightly
  slower. `--seed release` optimises the whole module at `--opt` (-O3), the way a release is
  built; gate a fold into the mains with it. Both kinds use the same work tree.
- **Parallel gates.** Each gate runs in its own copy of the seeded tree; the core budget
  is the host's free cores at dispatch (`nproc - loadavg`), split across gates and passed as
  `ELISA_JOBS`, `ELISA_INTERNAL_JOBS`, ... A run is detached on the host; if the ssh session
  drops, `remote_gate.sh --host H --attach <run-id>` re-attaches.
- **Logs leave the host as they come.** While attached, the run's `out`, per-gate logs,
  rc files and each gate's `build/gate-failures` are copied every minute to
  `build/remote-runs/<run-id>/` in the local checkout (`ELISA_REMOTE_MIRROR_SECS`), so a
  host that vanishes keeps nothing the Mac has not already seen. Result-cache entries stay
  on the host: their keys name the run directory, so another run could not reuse them.
- **Gate aliases.** gen3, diag, internal (baseline from `test/fixtures/semantic_internal.baseline`),
  escape, backend. Any other name runs the script `<name>.sh` below `test/parity/`.
- **Host-invalid rows.** `backend_native_smoke s1ir_module_triple` expects arm64.
  stage0's own native products segfault on Linux (exit 139): rows saying `stage0 exit=139`
  are the oracle's problem, not stage1's.
