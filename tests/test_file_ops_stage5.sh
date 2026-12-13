#!/usr/bin/env bash
# Student 3: reproducible functional, boundary and integration tests.
# Run from the repository root after building minishell.
set -euo pipefail
export LC_ALL=C
umask 022

ROOT=$(pwd -P)
BIN="$ROOT/minishell"
if [[ ! -x "$BIN" || ! -f "$ROOT/tests/test_unlink_open.c" ]]; then
    echo 'Run from the repository root after make.' >&2
    exit 1
fi
if [[ $(id -u) == 0 ]]; then
    echo 'Run as a normal user, not root (permission tests).' >&2
    exit 1
fi
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
trap 'echo "[FAIL] line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$WORK"
passed=0
run() { "$BIN" -c "$1"; }
pass() { printf '[PASS] %s\n' "$1"; passed=$((passed + 1)); }
reject() {
    local command=$1 rc=0
    timeout 5 "$BIN" -c "$command" > reject.out 2> reject.err || rc=$?
    if [[ $rc != 1 || ! -s reject.err ]]; then
        printf '[FAIL] Expected exit 1 and stderr: %s (exit %s)\n' "$command" "$rc" >&2
        cat reject.err >&2
        return 1
    fi
    pass "Rejected: $command"
}

echo '========== FILE OPERATIONS =========='
printf 'hello' > original
run 'mylink original hard'
[[ original -ef hard && $(stat -c %h original) == 2 ]]
pass 'Hard link inode and count'
run 'mysymlink original symbolic'
[[ -L symbolic && $(run 'myreadlink symbolic') == original ]]
pass 'Symbolic link and readlink'
long_target=$(printf '%0300d' 0)
run "mysymlink $long_target longlink"
[[ $(run 'myreadlink longlink') == "$long_target" && -L longlink && ! -e longlink ]]
pass 'Long dangling symbolic link (300 bytes)'
run 'mychmod 640 original'
[[ $(stat -c %a hard) == 640 ]]
pass 'chmod visible through hard link'
printf 'myumask 027 > mask.log\ntouch masked\nmkdir masked_dir\nmyumask\nexit\n' | "$BIN" > mask.stdout
[[ $(stat -c %a masked) == 640 && $(stat -c %a masked_dir) == 750 ]]
grep -Fq '0027' mask.log
pass 'Stateful umask with redirection and subsequent creation'
run 'myunlink hard'
[[ ! -e hard && $(stat -c %h original) == 1 ]]
run 'myunlink symbolic'
[[ ! -L symbolic && -f original ]]
pass 'Unlink names without removing surviving file'
for command in 'mylink' 'mylink missing hard' 'mylink original original' \
    'mysymlink' 'myreadlink original' 'myreadlink missing' \
    'mychmod 999 original' 'mychmod -1 original' 'mychmod 10000 original' \
    'mychmod 640 missing' 'myumask 888' 'myumask 1000' \
    'myunlink missing' 'myunlink masked_dir'; do
    reject "$command"
done

echo '========== COPY BOUNDARIES =========='
configs=(sys-byte sys-buffer-128 sys-buffer-1024 sys-buffer-8192 sys-buffer-65536 stdio-char stdio-buffer-128 stdio-buffer-1024 stdio-buffer-8192 stdio-buffer-65536)
mkdir copies
for size in 0 1 65536 65537; do
    head -c "$size" /dev/urandom > source.bin
    run 'mycat_bench source.bin copies/out' > copies.log
    for config in "${configs[@]}"; do
        output="copies/out.$config"
        [[ $(stat -c %s "$output") == "$size" ]]
        cmp source.bin "$output"
    done
    pass "All 10 configurations: $size bytes"
done
# Reuse all targets, previously larger than the new source.
printf 'short' > source.bin
run 'mycat_bench source.bin copies/out' > copies.log
for config in "${configs[@]}"; do
    cmp source.bin "copies/out.$config"
    [[ $(stat -c %s "copies/out.$config") == 5 ]]
done
pass 'All 10 existing targets truncated correctly'

# Quoted paths and each individual method.
cp source.bin 'source with space.bin'
for config in "${configs[@]}"; do
    case "$config" in
        sys-buffer-*|stdio-buffer-*) method="${config%-*} ${config##*-}" ;;
        *) method="$config" ;;
    esac
    run "mycat_bench 'source with space.bin' 'target with space.bin' $method"
    cmp source.bin 'target with space.bin'
    pass "Single mode and quoted paths: $config"
done

echo '========== BENCHMARK ERROR HANDLING =========='
cp source.bin source.saved
mkdir targetdir
mkfifo pipefile
ln source.bin source_alias
printf 'protected data' > protected
cp protected protected.saved
ln protected protected_alias
ln -s protected symlink_target
chmod 400 protected
for command in \
    'mycat_bench' \
    'mycat_bench source.bin' \
    'mycat_bench source.bin new unknown' \
    'mycat_bench source.bin new sys-buffer' \
    'mycat_bench source.bin new stdio-buffer 0' \
    'mycat_bench source.bin new sys-buffer 999' \
    'mycat_bench source.bin new sys-byte 1' \
    'mycat_bench missing new sys-byte' \
    'mycat_bench targetdir new sys-byte' \
    'mycat_bench pipefile new sys-byte' \
    'mycat_bench source.bin targetdir sys-byte' \
    'mycat_bench source.bin missingdir/new sys-byte' \
    'mycat_bench source.bin pipefile sys-byte' \
    'mycat_bench source.bin source.bin sys-byte' \
    'mycat_bench source.bin source_alias sys-byte' \
    'mycat_bench source.bin symlink_target sys-byte' \
    'mycat_bench source.bin protected sys-byte'; do
    reject "$command"
done
chmod 600 protected
reject 'mycat_bench source.bin protected sys-byte'
cmp source.bin source.saved
cmp protected protected.saved
[[ source.bin -ef source_alias && protected -ef protected_alias && -L symlink_target && -p pipefile ]]
pass 'Rejected targets and source contents preserved'
printf 'unreadable' > no_read
chmod 000 no_read
reject 'mycat_bench no_read new sys-byte'
chmod 600 no_read
printf 'protected' > no_write
chmod 400 no_write
reject 'mycat_bench source.bin no_write stdio-buffer 128'
[[ $(cat no_write) == protected ]]
chmod 600 no_write
pass 'Permission errors do not overwrite protected output'

echo '========== MODULE INTEGRATION =========='
mkdir tree
printf '1234567890' > tree/original
run 'mylink tree/original tree/hard'
run 'mysymlink original tree/symbolic'
run 'mychmod 700 tree/original'
run 'myls -F tree > listing.txt'
grep -Fxq 'original*' listing.txt
grep -Fxq 'hard*' listing.txt
grep -Fxq 'symbolic@' listing.txt
pass 'myls observes link types and permissions'
run 'mydu tree > tracked.txt'
run 'mydu -n tree > untracked.txt'
grep -Fq 'Total logical size: 10 bytes' tracked.txt
grep -Fq 'Total logical size: 20 bytes' untracked.txt
cat tracked.txt untracked.txt
pass 'mydu detects duplicate inode and skips symbolic link'
run 'mycat_bench tree/original tree/copy stdio-buffer 128'
run 'mydu tree > after_copy.txt'
grep -Fq 'Total logical size: 20 bytes' after_copy.txt
pass 'mydu counts independent benchmark copy'
run 'mycat_bench source.bin copies/redirected > bench.stdout'
grep -Fq '[SUCCESS] All 10 copies verified' bench.stdout
for config in "${configs[@]}"; do cmp source.bin "copies/redirected.$config"; done
pass 'Benchmark output redirection with all copies verified'

echo '========== OPEN UNLINK TEST =========='
gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g \
    "$ROOT/tests/test_unlink_open.c" -o unlink_test
./unlink_test unlink_sample
[[ ! -e unlink_sample && ! -L unlink_sample ]]
pass 'Open descriptor remains readable after unlink'

echo '========== STAGE 5 SUMMARY =========='
printf '[SUCCESS] %d test groups/checks passed\n' "$passed"
