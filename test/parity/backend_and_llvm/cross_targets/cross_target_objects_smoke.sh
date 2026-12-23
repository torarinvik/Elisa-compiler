#!/usr/bin/env bash
# A compiler writes the same -O3 object for a target on every system it runs on. The digests in
# cross_target_objects.sha256 are those of the benchmark programs for three targets; a choice that
# follows the compiler's own system gives another digest on one of the systems.
#
# A change of the code generator, the standard library or a program changes the digests:
#   cross_target_objects_smoke.sh --update
# writes them anew. Do that once per collected version on Linux, then run the check on the Mac: only
# that shows that both agree. LLVM writes the code, so the file names its version, and another
# version needs an update too.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
BASELINE="$ROOT/test/parity/backend_and_llvm/cross_targets/cross_target_objects.sha256"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/cross-target-objects.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# Flags that describe the compiler's own system must not reach a build for another target.
unset ELISA_HOST_LINUX ELISA_HOST_X86_64 ELISA_HOST_WINDOWS
export ELISACORE_STD_INTERNALS=1 LC_ALL=C

programs=(binary-trees fannkuch-redux fasta k-nucleotide mandelbrot n-body reverse-complement spectralnorm)
targets=(arm64-apple-macosx14.0.0 aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu)
cd "$WORK"
for target in "${targets[@]}"; do
    mkdir "$target"
    for program in "${programs[@]}"; do
        "$STAGE1" -target-triple "$target" -O3 -emit obj -o "$target/$program.o" \
            "$ROOT/test/bench/benchmarksgame/$program.elisa" > log 2>&1 || {
            echo "cross-target objects FAIL: $program for $target was refused" >&2
            cat log >&2
            exit 1
        }
    done
done
{
    echo "# LLVM $("$ELISA_LLVM_BIN_DIR/llvm-config" --version)"
    elisa_sha256 */*.o
} > found

if [[ "${1:-}" == --update ]]; then
    cp found "$BASELINE"
    echo "cross-target objects: wrote $(grep -c '\.o$' found) digests"
    exit 0
fi
diff -u "$BASELINE" found || {
    cat >&2 <<'MESSAGE'
cross-target objects FAIL: the digests are not those of cross_target_objects.sha256.
A changed digest alone is no fault: every change of the code generator, the standard library, LLVM
or one of the programs changes it. Renew the file once per collected version on Linux with
    cross_target_objects_smoke.sh --update
and run the check on the Mac with the same sources. Only a difference there is a fault: the
compiler then writes other objects for one target on another system.
MESSAGE
    exit 1
}
echo "cross-target objects smoke: OK (${#programs[@]} programs, ${#targets[@]} targets)"
