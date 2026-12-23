#!/usr/bin/env bash
# Finish the copy of a compiler that install_stage1.sh is about to publish:
#
#   freeze_seed_inputs.sh STAGING DESTINATION
#
# STAGING holds the copy, DESTINATION is where it will be. The product must be the one its
# receipt (elisac-stage1.provenance.json) describes. The bootstrap compiler and runtime object
# that seeded it are copied beside it, with the same digests, and the receipt then names those
# copies, so that nothing in it refers to a checkout that may change.
#
# Installing must work where there is no Python, so this reads the receipt with awk. That is
# possible because stage1_provenance.py writes one key to a line, two spaces deeper for each
# level.
set -euo pipefail

SUPPORT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
. "$SUPPORT/../platform.sh"
STAGING="$1"
DESTINATION="$2"
RECEIPT="$STAGING/bin/elisac-stage1.provenance.json"

fail() { echo "cannot freeze Stage1 snapshot seed inputs: $1" >&2; exit 2; }

# Sets `path` to the names of the key on this line and of those around it, joined by dots, or
# to "" on a line without a key.
RECEIPT_PATHS='
{
    path = ""
    if (match($0, /^ *"[^"]*": /)) {
        match($0, /^ */)
        depth = RLENGTH / 2
        key = substr($0, RLENGTH + 2)
        sub(/": .*/, "", key)
        names[depth] = key
        for (deeper = depth + 1; deeper in names; deeper++) delete names[deeper]
        path = names[1]
        for (level = 2; level <= depth; level++) path = path "." names[level]
    }
}'

# receipt_value PATH: the value at PATH, a string without its quotes, or nothing where there is
# none or it is null.
receipt_value() {
    WANTED="$1" awk "$RECEIPT_PATHS"'
        path != "" && path == ENVIRON["WANTED"] {
            sub(/^ *"[^"]*": /, "")
            sub(/,$/, "")
            if ($0 != "null") {
                gsub(/^"|"$/, "")
                gsub(/\\"/, "\"")
                gsub(/\\\\/, "\\")
                print
            }
            exit
        }' "$RECEIPT"
}

digest() { elisa_sha256 <"$1" | cut -d ' ' -f 1; }

is_digest() { [[ "$1" =~ ^[0-9a-f]{64}$ ]]; }

# freeze FIELD FILE: copies the artifact that the receipt names in FIELD to seed-inputs/FILE.
freeze() {
    local source expected target="$STAGING/seed-inputs/$2"
    source="$(receipt_value "seed_configuration.$1.path")"
    expected="$(receipt_value "seed_configuration.$1.sha256")"
    [[ -n "$source" ]] && is_digest "$expected" || fail "product provenance has an invalid $1 identity"
    mkdir -p "$STAGING/seed-inputs"
    cp -p "$source" "$target" || fail "recorded $1 is gone: $source"
    [[ "$(digest "$target")" == "$expected" ]] || fail "recorded $1 changed; rebuild Stage1 before installing"
}

product_digest="$(receipt_value product_sha256)"
is_digest "$product_digest" || fail "product provenance is missing its binary identity"
[[ "$(digest "$STAGING/bin/elisac-stage1")" == "$product_digest" ]] || fail "product binary does not match its recorded digest"

freeze bootstrap_compiler compiler
if [[ -n "$(receipt_value seed_configuration.bootstrap_runtime_object.path)" ]]; then
    freeze bootstrap_runtime_object runtime.o
    [[ "$(digest "$STAGING/seed-inputs/runtime.o")" == "$(receipt_value seed_configuration.bootstrap_runtime_expected_sha256)" ]] ||
        fail "bootstrap runtime does not match its pinned digest"
fi

# The receipt names the published copies. `installed_snapshot` tells stage1_provenance.py to
# compare it with the LLVM it runs with, and not with the toolchain that seeded it, which the
# host may update on its own.
quoted_destination="$(printf '%s' "$DESTINATION" | sed 's/\\/\\\\/g; s/"/\\"/g')"
SEED_INPUTS="$quoted_destination/seed-inputs" awk "$RECEIPT_PATHS"'
    NR == 1 { print; print "  \"installed_snapshot\": true,"; next }
    path == "installed_snapshot" { next }
    path == "seed_configuration.bootstrap_compiler.path" { named("compiler"); next }
    path == "seed_configuration.bootstrap_runtime_object.path" { named("runtime.o"); next }
    { print }
    function named(file) {
        comma = /,$/ ? "," : ""
        print "      \"path\": \"" ENVIRON["SEED_INPUTS"] "/" file "\"" comma
    }' "$RECEIPT" >"$RECEIPT.frozen"
mv "$RECEIPT.frozen" "$RECEIPT"

# The release series of LLVM that the product was built with, for SNAPSHOT.
receipt_value llvm_toolchain.llvm_version | sed -nE 's/^([0-9]+\.[0-9]+).*/\1/p'
