#!/usr/bin/env bash
# One-command toolchain setup for a fresh Ubuntu 24.04 x86_64 gate host (memory note
# linux-gate-host). Idempotent: re-running skips what is already installed.
#
#   tools/remote/setup_host.sh <host-alias>        # from the Mac (alias from hosts.local)
#   bash setup_host.sh --local                      # on the host itself
#
# Installs: the latest stable LLVM from apt.llvm.org (or the explicitly selected
# ELISA_REMOTE_LLVM major), the pinned z3 release binary (apt's older z3 is much slower
# on contract-bearing compiles), the pinned Go, Node and ripgrep releases, and
# the clang shim at /root/elisa/bin/clang (= tools/remote/clang_shim: dead_strip -> --gc-sections, drop
# -stack_size, -lLLVM -> the selected LLVM shared library, -no-pie +
# --unresolved-symbols=ignore-all on links).
# Work dir: /root/elisa. The box is SHARED (another session uses clang-19 from apt): nothing
# here touches /usr/local/bin, the default clang, update-alternatives or any global PATH.
# Our shim, z3 and llvm-config live in /root/elisa/bin and only our scripts put it on PATH.
set -euo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${1:-}" != --local ]]; then
  source "$HERE/hosts.sh"; host_ssh_args "${1:?host alias}"
  ssh "${SSH_ARGS[@]}" "mkdir -p /root/elisa && cat > /root/elisa/setup_host.sh" < "$HERE/setup_host.sh"
  ssh "${SSH_ARGS[@]}" "cat > /root/elisa/clang_shim" < "$HERE/clang_shim"
  exec ssh "${SSH_ARGS[@]}" "bash /root/elisa/setup_host.sh --local"
fi
# Every box runs these exact releases; each download must match its published SHA-256.
GO_VERSION=1.27.4
GO_ARCHIVE_SHA256=7226736c2339719cda28fbf3a54d71aa63bcefe376e98cef00034268dab24840
Z3_VERSION=5.4.1
Z3_ARCHIVE_SHA256=b548bac48ef2452b4e09ea2945cf4b011d5f43fcf39e4799df268ee7e0769d85
NODE_VERSION=26.14.0
NODE_ARCHIVE_SHA256=9d71dc178e15eb59247e7acfc863b1ad501d0c8feffbec81ff775d43cfb0e8f1
RIPGREP_VERSION=16.0.0
RIPGREP_ARCHIVE_SHA256=54268ab4643c00a290a29b0086066d64b3f56236dd805ec64629a86f9bd29fd0
# ELISA_REMOTE_ROOT relocates the work dir on a box where /root/elisa is not ours.
# ELISA_REMOTE_LLVM_CONFIG selects an exact installed toolchain; ELISA_REMOTE_LLVM pins a
# major for reproducible remote runs. With neither set, install/select apt.llvm.org's latest.
W="${ELISA_REMOTE_ROOT:-/root/elisa}"
B="$W/bin"; mkdir -p "$B" "$W/tmp"
export DEBIAN_FRONTEND=noninteractive
log() { echo "[setup $(date +%T)] $*"; }
# Downloads url to destination and stops the setup unless the file's SHA-256 is expected_sha256.
download_verified() {
  local url="$1" destination="$2" expected_sha256="$3"
  wget -qO "$destination" "$url"
  if ! printf '%s  %s\n' "$expected_sha256" "$destination" | sha256sum --check --quiet -; then
    rm -f "$destination"
    log "SHA-256 mismatch for $url (expected $expected_sha256)"
    exit 2
  fi
}
select_existing_llvm_config() {
  local candidate
  if [[ -n "${ELISA_REMOTE_LLVM_CONFIG:-}" && -x "$ELISA_REMOTE_LLVM_CONFIG" ]]; then
    printf '%s\n' "$ELISA_REMOTE_LLVM_CONFIG"
    return 0
  fi
  if [[ -n "${ELISA_REMOTE_LLVM:-}" ]]; then
    candidate="/usr/lib/llvm-${ELISA_REMOTE_LLVM}/bin/llvm-config"
    [[ -x "$candidate" ]] && { printf '%s\n' "$candidate"; return 0; }
  fi
  if [[ -x "$B/llvm-config" ]]; then
    printf '%s\n' "$B/llvm-config"
    return 0
  fi
  if [[ -n "${ELISA_REMOTE_ROOT:-}" ]]; then
    for candidate in /usr/lib/llvm-*/bin/llvm-config; do
      [[ -x "$candidate" ]] && printf '%s\n' "$candidate"
    done | sort -V | tail -n 1
  fi
}

LLVM_CONFIG="$(select_existing_llvm_config || true)"
LLVM_BIN_DIR=""
if [[ -n "$LLVM_CONFIG" ]]; then
  LLVM_BIN_DIR="$("$LLVM_CONFIG" --bindir 2>/dev/null || true)"
fi
if [[ -z "$LLVM_BIN_DIR" || ! -x "$LLVM_BIN_DIR/clang" ]]; then
  log "apt base"
  apt-get update -qq
  apt-get install -y -qq wget curl gnupg lsb-release software-properties-common unzip file gdb \
    build-essential rsync python3 git time zstd >/dev/null
  log "LLVM from apt.llvm.org"
  wget -qO "$W/tmp/llvm.sh" https://apt.llvm.org/llvm.sh && chmod +x "$W/tmp/llvm.sh"
  if [[ -n "${ELISA_REMOTE_LLVM:-}" ]]; then
    "$W/tmp/llvm.sh" "$ELISA_REMOTE_LLVM" >/dev/null
    apt-get install -y -qq "llvm-${ELISA_REMOTE_LLVM}-dev" "clang-${ELISA_REMOTE_LLVM}" "lld-${ELISA_REMOTE_LLVM}" "libpolly-${ELISA_REMOTE_LLVM}-dev" >/dev/null
  else
    "$W/tmp/llvm.sh" >/dev/null
    apt-get install -y -qq llvm-dev clang lld >/dev/null
  fi
  LLVM_CONFIG="$(select_existing_llvm_config || true)"
  if [[ -z "$LLVM_CONFIG" ]]; then
    LLVM_CONFIG="$(for candidate in /usr/lib/llvm-*/bin/llvm-config; do
      [[ -x "$candidate" ]] && printf '%s\n' "$candidate"
    done | sort -V | tail -n 1)"
  fi
  [[ -n "$LLVM_CONFIG" ]] || { log "llvm-config not found after installation"; exit 2; }
  LLVM_BIN_DIR="$("$LLVM_CONFIG" --bindir)"
fi
LLVM_LIB_DIR="$("$LLVM_CONFIG" --libdir)"
LLVM_INCLUDE_DIR="$("$LLVM_CONFIG" --includedir)"
[[ -x "$LLVM_BIN_DIR/clang" ]] || { log "selected LLVM has no clang: $LLVM_CONFIG"; exit 2; }
LLVM_CONFIG="$(readlink -f "$LLVM_CONFIG")"
ln -sfn "$LLVM_CONFIG" "$B/llvm-config"
if [[ ! -e "$LLVM_LIB_DIR/libLLVM.so" ]]; then
  llvm_shared="$(find "$LLVM_LIB_DIR" -maxdepth 1 -type f -name 'libLLVM-*.so*' -print 2>/dev/null | sort -V | tail -n 1)"
  [[ -n "$llvm_shared" ]] && ln -sfn "$llvm_shared" "$LLVM_LIB_DIR/libLLVM.so"
fi
if [[ ! -e "$LLVM_LIB_DIR/libLLVM-C.so" && -e "$LLVM_LIB_DIR/libLLVM.so" ]]; then
  ln -sfn "$LLVM_LIB_DIR/libLLVM.so" "$LLVM_LIB_DIR/libLLVM-C.so"
fi
if ! "$B/z3" --version 2>/dev/null | grep -q "version $Z3_VERSION "; then
  log "z3 $Z3_VERSION release binary"
  download_verified "https://github.com/Z3Prover/z3/releases/download/z3-$Z3_VERSION/z3-$Z3_VERSION-x64-glibc-2.39.zip" \
    "$W/tmp/z3.zip" "$Z3_ARCHIVE_SHA256"
  rm -rf "$W/tmp/z3x" && unzip -q "$W/tmp/z3.zip" -d "$W/tmp/z3x"
  install -m755 "$(find "$W/tmp/z3x" -path '*/bin/z3' -type f | head -1)" "$B/z3"
fi
if ! "$W/go/bin/go" version 2>/dev/null | grep -q "go$GO_VERSION "; then
  log "Go $GO_VERSION"
  download_verified "https://go.dev/dl/go$GO_VERSION.linux-amd64.tar.gz" "$W/tmp/go.tgz" "$GO_ARCHIVE_SHA256"
  rm -rf "$W/go" && tar -C "$W" -xzf "$W/tmp/go.tgz"
fi
# The checks run WebAssembly programs under node and search sources with rg.
if ! "$B/node" --version 2>/dev/null | grep -qx "v$NODE_VERSION"; then
  log "Node $NODE_VERSION"
  download_verified "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-x64.tar.xz" \
    "$W/tmp/node.tar.xz" "$NODE_ARCHIVE_SHA256"
  rm -rf "$W/node" && mkdir -p "$W/node" && tar -C "$W/node" --strip-components=1 -xJf "$W/tmp/node.tar.xz"
  ln -sfn "$W/node/bin/node" "$B/node"
fi
if ! "$B/rg" --version 2>/dev/null | grep -q "^ripgrep $RIPGREP_VERSION\b"; then
  log "ripgrep $RIPGREP_VERSION"
  download_verified "https://github.com/BurntSushi/ripgrep/releases/download/$RIPGREP_VERSION/ripgrep-$RIPGREP_VERSION-x86_64-unknown-linux-musl.tar.gz" \
    "$W/tmp/ripgrep.tar.gz" "$RIPGREP_ARCHIVE_SHA256"
  rm -rf "$W/tmp/ripgrep" && mkdir -p "$W/tmp/ripgrep" && tar -C "$W/tmp/ripgrep" -xzf "$W/tmp/ripgrep.tar.gz"
  install -m755 "$(find "$W/tmp/ripgrep" -name rg -type f | head -1)" "$B/rg"
fi
if [[ -f $W/clang_shim ]]; then
  install -m755 $W/clang_shim $B/clang
  for n in clang++ cc; do ln -sf clang $B/$n; done
fi
log "versions:"; $B/z3 --version; $W/go/bin/go version; $B/llvm-config --version
echo "node $($B/node --version)"; $B/rg --version | head -1
 nproc; cat /sys/fs/cgroup/cpu.max 2>/dev/null || echo "cpu.max: absent (no CPU cap)"
