#!/usr/bin/env bash
# A clean worktree must be able to start the stage1 seed build. This uses tiny stubs for
# stage0, llvm-config, and clang so the test exercises lock/output ordering without doing a
# full self-host compile.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-seed-smoke.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

mkdir -p "$WORK/scripts" "$WORK/src/driver" "$WORK/core/compiler/bin" "$WORK/core/compiler/src" "$WORK/lib" "$WORK/tmp"
# The linker's name for a shared library, as the provenance probe looks for it.
LLVM_LIBRARY_NAME=libLLVM.so
[[ "$(uname -s)" != Darwin ]] || LLVM_LIBRARY_NAME=libLLVM.dylib
printf '%s\n' 'fake llvm library' > "$WORK/lib/$LLVM_LIBRARY_NAME"
# The wrapper sources its seed half, so the fixture worktree needs both files --
# and the seed half shells out to write_profiler_hook_fallbacks.sh to refresh the
# runtime's optional-hook object (3c7e6552), so that has to come along too or the
# seed dies on a missing file in a worktree that is otherwise complete.
# The provenance manifest fingerprints every build helper, including the object cache.
for part in \
  platform.sh \
  run_with_timeout.py \
  elisac_stage1.sh \
  stage1_object_cache/stage1_object_cache.py \
  stage1_object_cache/stage1_object_cache_files.py \
  stage1_object_cache/stage1_object_cache_merger.py \
  stage1_artifact_fingerprint.py \
  stage1_toolchain_fingerprint.py \
  stage1_build_support/stage1_seed_deadline.py \
  process_rss.sh \
  assert_stage0_fresh.sh \
  assert_stage1_fresh.sh \
  elisac_stage1_seed.sh \
  stage1_build_support/elisac_stage1_seed_link.sh \
  stage1_build_support/stage0_progress.sh \
  stage1_build_support/wait_for_files.py \
  write_profiler_hook_fallbacks.sh \
  profiler_hook_fallbacks.h \
  build_runtime_object.sh \
  build_stage1_llvm_bridge.sh \
  stage1_provenance.py \
  stage1_build_support/stage0_provenance.py; do
  mkdir -p "$(dirname "$WORK/scripts/$part")"
  cp "$ROOT/scripts/$part" "$WORK/scripts/$part"
done
printf '%s\n' '# seed fixture source' > "$WORK/src/driver/elisac.elisa"
mkdir -p "$WORK/src/backend"
# Every bridge source the build script names gets a stub, so the fixture follows its list.
for source in $(sed -n 's|^  "\$backend/\(.*\)\.cpp"$|\1|p' "$ROOT/scripts/build_stage1_llvm_bridge.sh"); do
  mkdir -p "$(dirname "$WORK/src/backend/$source")"
  printf '%s\n' '// LLVM bridge fixture' > "$WORK/src/backend/$source.cpp"
done
# The seed builds the runtime object after the product (70589584), and that helper
# reads elisacore_std/native_runtime_support.elisa and fingerprints the whole
# directory. A clean worktree has one; this fixture stubs it, in keeping with the
# stub stage0/clang above -- the gate is about lock and output ordering, not about
# compiling a real runtime.
mkdir -p "$WORK/elisacore_std"
printf '%s\n' '# seed fixture runtime source' > "$WORK/elisacore_std/native_runtime_support.elisa"

# Both freshness guards are part of the path under test. Give the fixture source tree a
# real revision, and build a tiny Go stage0 stub with VCS metadata instead of bypassing
# assert_stage0_fresh.sh or asking a shell script to impersonate a Go product.
git -C "$WORK" init -q
git -C "$WORK" config user.name seed-fresh-worktree-smoke
git -C "$WORK" config user.email seed-fresh-worktree-smoke@example.invalid
git -C "$WORK" add scripts src elisacore_std
git -C "$WORK" commit -qm 'seed smoke fixture source'

cat > "$WORK/core/compiler/go.mod" <<'MOD'
module elisacore

go 1.22
MOD
cat > "$WORK/core/compiler/src/main.go" <<'GO'
package main

import (
	"os"
	"sort"
	"strings"
	"time"
)

// Leaves the variables that a real Stage0 has in the key of its caches, and works as long as it is told.
func main() {
	settings := []string{}
	for _, setting := range os.Environ() {
		if strings.HasPrefix(setting, "ELISA") {
			settings = append(settings, setting+"\n")
		}
	}
	sort.Strings(settings)
	if os.WriteFile(os.Getenv("FAKE_STAGE0_SETTINGS"), []byte(strings.Join(settings, "")), 0o644) != nil {
		os.Exit(1)
	}
	if work, err := time.ParseDuration(os.Getenv("FAKE_STAGE0_WORK")); err == nil {
		time.Sleep(work)
	}
	for index := 1; index+1 < len(os.Args); index++ {
		if os.Args[index] == "-o" {
			if err := os.WriteFile(os.Args[index+1], []byte("fake object\\n"), 0o644); err != nil {
				os.Exit(1)
			}
			return
		}
	}
	os.Exit(2)
}
GO
printf '%s\n' '/bin/' > "$WORK/core/compiler/.gitignore"
git -C "$WORK/core/compiler" init -q
git -C "$WORK/core/compiler" config user.name seed-fresh-worktree-smoke
git -C "$WORK/core/compiler" config user.email seed-fresh-worktree-smoke@example.invalid
git -C "$WORK/core/compiler" add go.mod src/main.go .gitignore
git -C "$WORK/core/compiler" commit -qm 'seed smoke stage0 stub source'
go -C "$WORK/core/compiler" build -buildvcs=true -o "$WORK/core/compiler/bin/elisac" ./src

# The stubs write a BYTE, not an empty file: build_runtime_object.sh refuses to
# publish a zero-length runtime object now, and a stub that produces nothing makes
# the seed fail for a reason this gate is not about. Provenance also asks LLVM for
# its version and selected shared-library path, so model those queries explicitly.
cat > "$WORK/llvm-config" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  --version) echo "23.1.3" ;;
  --bindir) echo "$FAKE_LLVM_BINDIR" ;;
  --libdir) echo "$FAKE_LLVM_LIBDIR" ;;
  --cxxflags) echo "-std=c++17" ;;
  "--link-shared --libfiles") echo "$FAKE_LLVM_LIBDIR/$FAKE_LLVM_LIBRARY_NAME" ;;
  *) echo "unsupported llvm-config arguments: $*" >&2; exit 2 ;;
esac
STUB
chmod +x "$WORK/llvm-config"

# The provenance probe resolves and fingerprints the external linker selected by Clang.
# Keep that tool deterministic in this smoke fixture instead of interrogating the host linker.
cat > "$WORK/ld" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  -v|--version) echo "seed-fresh-worktree-smoke linker" ;;
esac
STUB
chmod +x "$WORK/ld"

# The stage1 PRODUCT this stub "links" is executed by the seed to build the runtime
# object, so it has to be a working script rather than a touched file -- and it has to
# write a non-empty object, because build_runtime_object.sh refuses to publish a
# zero-length one now. Written as a heredoc: the nested quoting of the printf-args form
# was unreadable and got the escaping wrong twice.
cat > "$WORK/clang" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--version" ]]; then
  echo "clang version seed-fresh-worktree-smoke"
  exit 0
fi
if [[ "${1:-}" == "-###" ]]; then
  printf '"%s" -v\n' "$FAKE_LINKER" >&2
  exit 0
fi
if [[ ! -e "$FAKE_CLANG_ARGS" ]]; then
  printf '%s\n' "$@" > "$FAKE_CLANG_ARGS"
fi
out=""
need_out=0
for arg in "$@"; do
  if [[ "$need_out" == 1 ]]; then out="$arg"; need_out=0; continue; fi
  [[ "$arg" == "-o" ]] && need_out=1
done
[[ -n "$out" ]]
cat > "$out" <<'PRODUCT'
#!/usr/bin/env bash
set -uo pipefail
if [[ "${FAKE_RUNTIME_FAIL:-0}" == 1 ]]; then
  echo 'injected runtime build failure' >&2
  exit 9
fi
o=""
n=0
for a in "$@"; do
  if [[ "$n" == 1 ]]; then o="$a"; n=0; continue; fi
  [[ "$a" == "-o" ]] && n=1
done
[[ -n "$o" ]] && printf 'fake object\n' > "$o"
exit 0
PRODUCT
if [[ "${FAKE_RUNTIME_FAIL:-0}" == 1 ]]; then
  echo '# different compiler image' >> "$out"
fi
chmod +x "$out"
STUB
chmod +x "$WORK/clang"
cat > "$WORK/clang++" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--version" ]]; then
  echo "clang version seed-fresh-worktree-smoke"
  exit 0
fi
out=""; next=0
for arg in "$@"; do
  if [[ "$next" == 1 ]]; then out="$arg"; next=0; continue; fi
  [[ "$arg" == "-o" ]] && next=1
done
[[ -n "$out" ]]
printf 'fake bridge object\n' > "$out"
STUB
chmod +x "$WORK/clang++"

# Every output path the seed honours is pinned inside the fixture. run_all exports
# ELISA_RUNTIME_OBJ pointing at the real tree, and build_runtime_object.sh honours it over
# its own $ROOT. Without the pin this fixture's stub clang would write its fake object over
# build/runtime/elisacore_runtime.o, and every gate that links against the runtime would
# fail with `ld: unknown file type`.
# Keep this stub seed's lock private; a real Stage1 seed on the host stays serialized.
# The LLVM locations are pinned too: run_all exports the real ones from platform.sh, and a
# seed that fingerprints them is stale against the freshness check below, which uses the stubs.
seed() {
  FAKE_LLVM_LIBDIR="$WORK/lib" \
  FAKE_LLVM_BINDIR="$WORK" \
  FAKE_LLVM_LIBRARY_NAME="$LLVM_LIBRARY_NAME" \
  TMPDIR="$WORK/tmp" \
  ELISA_STAGE1_GLOBAL_SEED_LOCK_DIR="$WORK/tmp/elisac-stage1-global-seed.lock" \
  ELISA_RUNTIME_OBJ="$WORK/build/runtime/elisacore_runtime.o" \
  ELISA_PARSE_REPORT="$WORK/build/parse_report" \
  FAKE_CLANG_ARGS="$WORK/clang.args" \
  FAKE_STAGE0_SETTINGS="$WORK/stage0.settings" \
  ELISACORE_SMT_CACHE_DIR="$WORK/proofs" \
  FAKE_LINKER="$WORK/ld" \
  ELISA_CORE="$WORK/core" \
  ELISA_STAGE0_SOURCE_ROOT="$WORK/core/compiler" \
  ELISACORE_BIN="$WORK/core/compiler/bin/elisac" \
  ELISA_STAGE1_BIN="$WORK/bin/elisac-stage1" \
  LLVM_CONFIG="$WORK/llvm-config" \
  ELISA_LLVM_BIN_DIR="$WORK" \
  ELISA_LLVM_LIBDIR="$WORK/lib" \
  ELISA_LLVM_LIBS="-lLLVM" \
  ELISA_LLVM_CXX="$WORK/clang++" \
  ELISA_CLANG="$WORK/clang" \
    bash "$WORK/scripts/elisac_stage1.sh" --seed >"$WORK/seed.log" 2>&1
}
# A killed bootstrap may leave its inputs and object under the dead lock.
stale_lock="$WORK/build/.elisac-stage1-seed.lock"
mkdir -p "$stale_lock/staging.2147483647"
printf '%s\n' 2147483647 > "$stale_lock/pid"
printf '%s\n' incomplete > "$stale_lock/staging.2147483647/elisac_stage1.o"
if ! seed; then
  cat "$WORK/seed.log" >&2
  exit 1
fi

grep -F "seed: building Stage1 product with stage0 bootstrap compiler $WORK/core/compiler/bin/elisac" "$WORK/seed.log" >/dev/null
# A fresh worktree has cold caches, so its seed runs under the one-hour guard.
grep -F "seed: cold caches (this tree has no earlier seed)" "$WORK/seed.log" >/dev/null

[[ -x "$WORK/bin/elisac-stage1" ]] || failed_here
[[ -f "$WORK/build/elisac_stage1.o" ]] || failed_here
[[ ! -e "$WORK/build/.elisac-stage1-seed.lock" ]] || failed_here
[[ ! -e "$WORK/tmp/elisac-stage1-global-seed.lock" ]] || failed_here
seed_link_output="$(awk 'previous == "-o" { print; exit } { previous = $0 }' "$WORK/clang.args")"
[[ "$(basename "$seed_link_output")" == "elisac-stage1" ]] || failed_here
grep -Fx -- "$(dirname "$seed_link_output")/elisac_stage1_profile_hooks.c" "$WORK/clang.args" >/dev/null
[[ ! -e "$(dirname "$seed_link_output")" ]] || failed_here
# The freshness check fingerprints the bootstrap compiler from ELISACORE_BIN, so it must
# see the fixture's Stage0, and the fixture's sources, not the ones the caller (or
# run_all, through ELISA_STAGE0_SOURCE_ROOT and its s0cache) exported.
ELISA_CORE="$WORK/core" \
ELISA_STAGE0_SOURCE_ROOT="$WORK/core/compiler" \
ELISACORE_BIN="$WORK/core/compiler/bin/elisac" \
FAKE_LINKER="$WORK/ld" \
FAKE_LLVM_BINDIR="$WORK" \
FAKE_LLVM_LIBDIR="$WORK/lib" \
FAKE_LLVM_LIBRARY_NAME="$LLVM_LIBRARY_NAME" \
LLVM_CONFIG="$WORK/llvm-config" \
ELISA_LLVM_CXX="$WORK/clang++" \
ELISA_CLANG="$WORK/clang" \
ELISA_LLVM_BIN_DIR="$WORK" \
ELISA_LLVM_LIBDIR="$WORK/lib" \
ELISA_LLVM_LIBS="-lLLVM" \
  bash "$WORK/scripts/assert_stage1_fresh.sh" "$WORK/bin/elisac-stage1"
grep -Fx -- '-fno-builtin' "$WORK/clang.args" >/dev/null
case "$(uname -s)" in
  Linux)
    grep -Fx -- '-no-pie' "$WORK/clang.args" >/dev/null
    grep -Fx -- '-Wl,--gc-sections' "$WORK/clang.args" >/dev/null
    must_fail grep -Fx -- '-Wl,-dead_strip' "$WORK/clang.args" >/dev/null
    must_fail grep -Fx -- '-Wl,-stack_size,0x20000000' "$WORK/clang.args" >/dev/null
    ;;
  Darwin)
    grep -Fx -- '-Wl,-dead_strip' "$WORK/clang.args" >/dev/null
    grep -Fx -- '-Wl,-stack_size,0x20000000' "$WORK/clang.args" >/dev/null
    must_fail grep -Fx -- '-no-pie' "$WORK/clang.args" >/dev/null
    must_fail grep -Fx -- '-Wl,--gc-sections' "$WORK/clang.args" >/dev/null
    ;;
  *)
    echo "seed_fresh_worktree_smoke: unsupported host $(uname -s)" >&2
    exit 2
    ;;
esac
# A seed after edits that misses its five seconds says so and goes on to its product.
mkdir -p "$WORK/proofs"
mv "$WORK/stage0.settings" "$WORK/stage0.settings.first"
rm "$WORK/bin/elisac-stage1"
if ! FAKE_STAGE0_WORK=7s ELISA_NPROC=1 ELISA_STAGE1_SEED_WAIT=1 seed; then
  cat "$WORK/seed.log" >&2
  exit 1
fi
must_fail grep -F "seed: cold caches" "$WORK/seed.log" >/dev/null
grep -F "seed: the seed after edits takes more than 5s; it goes on" "$WORK/seed.log" >/dev/null
[[ -x "$WORK/bin/elisac-stage1" ]] || failed_here
# Stage0 finds what the last seed stored only when both were given the same settings.
diff "$WORK/stage0.settings.first" "$WORK/stage0.settings"
# A failure after linking the compiler must preserve the last published set.
product="$WORK/bin/elisac-stage1"
runtime="$WORK/build/runtime/elisacore_runtime.o"
for file in "$product" "$product.provenance.json" "$runtime" "$runtime.inputs.sha256"; do
  cp "$file" "$file.last-good"
done
if FAKE_RUNTIME_FAIL=1 ELISA_RUNTIME_FORCE=1 seed; then
  echo 'seed unexpectedly accepted an unsuccessful runtime build' >&2
  exit 1
fi
grep -F 'injected runtime build failure' "$WORK/seed.log" >/dev/null
for file in "$product" "$product.provenance.json" "$runtime" "$runtime.inputs.sha256"; do
  cmp "$file" "$file.last-good"
done
[[ ! -e "$WORK/build/.elisac-stage1-seed.lock" ]] || failed_here
# While another seed holds the host lock, ELISA_STAGE1_SEED_WAIT=0 refuses with status 2.
# By default the seed waits, says whom it waits for, and builds once that seed is gone.
global_lock="$WORK/tmp/elisac-stage1-global-seed.lock"
mkdir "$global_lock"
sleep 60 &
holder=$!
printf '%s\n' "$holder" > "$global_lock/pid"
if ELISA_STAGE1_SEED_WAIT=0 seed; then
  echo 'seed ran beside another seed' >&2
  exit 1
fi
grep -F "another Elisa self-host seed is already running on this host (pid $holder)" "$WORK/seed.log" >/dev/null
[[ ! -e "$WORK/build/.elisac-stage1-seed.lock" ]] || failed_here
seed &
waiter=$!
for _ in $(seq 100); do
  grep -qF "seed: waiting for the Elisa self-host seed of pid $holder" "$WORK/seed.log" && break
  sleep 0.1
done
grep -F "seed: waiting for the Elisa self-host seed of pid $holder" "$WORK/seed.log" >/dev/null
kill "$holder"
wait "$holder" 2>/dev/null || true
if ! wait "$waiter"; then
  cat "$WORK/seed.log" >&2
  exit 1
fi
grep -F "seed: building Stage1 product with stage0 bootstrap compiler" "$WORK/seed.log" >/dev/null
[[ ! -e "$global_lock" ]] || failed_here
echo "seed_fresh_worktree_smoke OK"
