#!/usr/bin/env bash
# Files written and read whole, with elisacore_std/whole_files.elisa: permissions, links, limits and refusals on the host; the
# order in which contents and names reach the drive; and each call that may fail made to fail once, after which the path has
# the earlier content or the new one as the error says, and nothing else is left. Other systems compile it.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
NM="${ELISA_LLVM_NM:-$ELISA_LLVM_BIN_DIR/llvm-nm}"
SOURCE="$ROOT/test/repro/code_generation/whole_files/whole_file_commands.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-whole-files.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "whole_files_smoke FAIL: $1" >&2; exit 1; }

# The statuses of the fixture for the errors.
PATH_REFUSED=10 MISSING=11 TAKEN=12 TOO_LONG=13 UNREADABLE=14 UNWRITTEN=15 UNCERTAIN=16

"$STAGE1" -Wnever-leak=strict -emit exe -O2 -o "$WORK/probe" "$SOURCE" >"$WORK/host.out" 2>&1 \
    || fail "the host build failed: $(cat "$WORK/host.out")"
! grep -q "warning" "$WORK/host.out" || fail "the host build warned: $(cat "$WORK/host.out")"

# ended STATUS ARGUMENTS...: the fixture ends with STATUS.
ended() {
    local wanted=$1 status=0
    shift
    "$WORK/probe" "$@" >"$WORK/said" || status=$?
    [[ $status == "$wanted" ]] || fail "\`$*\` ended with $status, not $wanted"
}
holds() { [[ "$(cat "$1")" == "$2" ]] || fail "$1 holds '$(cat "$1")', not '$2'"; }
permits() { [[ "$(ls -ld "$1" | cut -c1-10)" == "$2" ]] || fail "$1 is $(ls -ld "$1" | cut -c1-10), not $2"; }

mkdir "$WORK/files" "$WORK/files/inner"
cd "$WORK/files"
umask 022
ended 0 refused
ended 0 replaced one first; holds one first; permits one -rw-------
chmod 640 one
ended 0 replaced one second; holds one second; permits one -rw-r-----
ended 0 replaced one "" 420; holds one ""; permits one -rw-r--r--
ended 0 replaced "$WORK/files/one" third; holds one third; permits one -rw-r--r--
ended 0 created two first; holds two first; permits two -rw-------
ended $TAKEN created two second; holds two first
# A link stays, and leads to the new file. One that leads nowhere is left alone.
ln -s ../one inner/link; ln -s nowhere lost
ended 0 replaced_unconfirmed one soon; holds one soon; permits one -rw-r--r--
ended 0 replaced inner/link fourth; holds one fourth; [[ -L inner/link && ! -L one ]] || fail "a link was replaced"
for command in replaced created; do
    wanted=$UNWRITTEN; [[ $command == created ]] && wanted=$TAKEN
    ended $wanted $command lost text; [[ -L lost && ! -e nowhere ]] || fail "$command followed a link that leads nowhere"
    ended $wanted $command inner text; [[ -d inner ]] || fail "$command took the place of a directory"
    ended $UNWRITTEN $command absent/file text
done
mkfifo pipe
ended $UNWRITTEN replaced_unconfirmed pipe text; ended $UNWRITTEN replaced pipe text; [[ -p pipe ]] || fail "a pipe was replaced"

ended 0 read one 6; [[ "$(cat "$WORK/said")" == "6 664" ]] || fail "fourth was read as $(cat "$WORK/said")"
ended $TOO_LONG read one 5
: > empty; ended 0 read empty 0; [[ "$(cat "$WORK/said")" == "0 0" ]] || fail "an empty file held $(cat "$WORK/said")"
for size in 65535 65536 65537 200000; do
    head -c $size /dev/zero | tr '\0' '\1' > large
    ended 0 read large $size; [[ "$(cat "$WORK/said")" == "$size $size" ]] || fail "$size bytes were read as $(cat "$WORK/said")"
    ended 0 read large 18446744073709551615
    ended $TOO_LONG read large $((size - 1))
done
# A device without an end says nothing of its size.
ended $TOO_LONG read /dev/zero 100000
ended $MISSING read absent 10
ended $MISSING read lost 10
ended $UNREADABLE read inner 10

# Of several programs that create one file, one does.
for number in 1 2 3 4 5 6 7 8; do
    (status=0; "$WORK/probe" created shared "$number" || status=$?; echo $status > "$WORK/creator.$number") &
done
wait
[[ "$(cat "$WORK"/creator.* | sort | tr '\n' ' ')" == "0 $(printf "$TAKEN %.0s" 1 2 3 4 5 6 7)" ]] \
    || fail "eight creators ended with $(cat "$WORK"/creator.* | tr '\n' ' ')"
rm large
[[ "$(ls | tr '\n' ' ')" == "empty inner lost one pipe shared two " ]] || fail "files were left behind: $(ls | tr '\n' ' ')"

if [[ "$ELISA_HOST_OS" == Darwin ]]; then
    shared=-dynamiclib preload=DYLD_INSERT_LIBRARIES
else
    shared=-shared preload=LD_PRELOAD
fi
cc -Wall -Wextra -Werror $shared -fPIC -o "$WORK/watched" "$ROOT/test/parity/runtime_library/files/watched_files.c" -ldl \
    || fail "the library that watches the calls did not compile"

# watched COMMAND FAILURE: writes `new` over `old`, or where nothing stands, in an empty directory. FAILURE counts the call that
# fails, and 0 is none. The status is in $status, and the calls are in the file `calls`.
watched() {
    rm -rf "$WORK/watched-files" "$WORK/calls"
    mkdir "$WORK/watched-files"
    [[ $1 == created ]] || echo -n old > "$WORK/watched-files/file"
    status=0
    env "$preload=$WORK/watched" "WATCHED_FILES=$WORK/calls" "WATCHED_FAILURE=$2" \
        "$WORK/probe" "$1" "$WORK/watched-files/file" new || status=$?
}
line_of() { awk -F'\t' -v kind="$1" -v path="$2" '$1 == kind && $NF == path || $1 == kind && $2 == path && $3 != "" { print NR; exit }' "$WORK/calls"; }

for command in replaced created; do
    watched $command 0
    [[ $status == 0 ]] || fail "$command ended with $status while it was watched"
    place="$WORK/watched-files/file"
    staged="$(awk -F'\t' -v path="$place" '$1 == "named" && $3 == path { print $2 }' "$WORK/calls")"
    [[ -n "$staged" ]] || fail "$command gave no file its name"
    contents="$(line_of kept "$staged")" allowed="$(line_of allowed "$staged")"
    named="$(line_of named "$place")" directory="$(line_of kept "$WORK/watched-files")"
    grep -Fqx "$(printf 'kept\t%s\t3' "$staged")" "$WORK/calls" || fail "$command kept less than the content"
    (( allowed < contents && contents < named && named < directory )) \
        || fail "$command told the drive in another order: $(cat "$WORK/calls")"

    calls="$(wc -l < "$WORK/calls")" uncertain=0 unwritten=0
    for ((failure = 1; failure <= calls; failure++)); do
        watched $command $failure
        grep -q failed "$WORK/calls" || fail "$command made no call $failure to fail"
        held="$(cat "$place" 2>/dev/null || echo none)"
        earlier=old; [[ $command == created ]] && earlier=none
        case $status in
            0) expected=new ;;
            "$UNCERTAIN") uncertain=$((uncertain + 1)) expected=new ;;
            "$UNWRITTEN") unwritten=$((unwritten + 1)) expected=$earlier ;;
            *) expected= ;;
        esac
        [[ -n "$expected" && "$held" == "$expected" ]] \
            || fail "$command with call $failure failing ended with $status and left '$held'"
        [[ -z "$(ls "$WORK/watched-files" | grep -vx file)" ]] || fail "$command with call $failure failing left a file behind"
    done
    # On macOS a refused flush is tried again with fsync, so failing once is not always failure.
    if [[ "$ELISA_HOST_OS" == Darwin ]]; then
        (( unwritten >= 5 )) || fail "$command failed $unwritten times"
    else
        (( unwritten >= 6 && uncertain == 1 )) || fail "$command failed $unwritten times and was uncertain $uncertain times"
    fi
done

for triple in aarch64-unknown-linux-gnu x86_64-unknown-linux-gnu x86_64-unknown-freebsd aarch64-apple-macosx13.0 x86_64-apple-macosx13.0 aarch64-w64-windows-gnu; do
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$SOURCE" >"$WORK/$triple.out" 2>&1 \
        || fail "$triple did not compile: $(cat "$WORK/$triple.out")"
done
"$NM" "$WORK/x86_64-apple-macosx13.0.o" | grep -Fq 'stat$INODE64' || fail "Intel macOS does not look with stat\$INODE64"
"$NM" "$WORK/aarch64-unknown-linux-gnu.o" | grep -Eq ' U statx$' || fail "Linux does not look with statx"
"$NM" "$WORK/aarch64-w64-windows-gnu.o" | grep -Fq 'GetFileAttributesW' || fail "Windows does not look with GetFileAttributesW"
echo 'whole files smoke OK'
