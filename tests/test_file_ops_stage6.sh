#!/usr/bin/env bash
# Student 3: pre-PR resource and syscall checks.
# Run from repository root as a normal user on Linux.
set -euo pipefail
export LC_ALL=C
ROOT=$(pwd -P)
BIN="$ROOT/minishell"
[[ -f Makefile && -f src/file_ops.c && -f tests/test_unlink_open.c ]] || { echo 'Run from the repository root.' >&2; exit 1; }
[[ $(id -u) != 0 ]] || { echo 'Run as a normal user.' >&2; exit 1; }
for tool in gcc make valgrind strace cmp python3; do
    command -v "$tool" >/dev/null || { echo "Missing: $tool" >&2; exit 1; }
done
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
trap 'echo "[FAIL] line $LINENO: $BASH_COMMAND" >&2' ERR

echo '========== STRICT BUILD =========='
make clean
make CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'
echo '[PASS] Warning-free full build'

gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g tests/test_unlink_open.c -o "$WORK/unlink_test"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git diff --check
fi
cd "$WORK"
# Non-aligned binary data, including 0x00 and 0xff.
python3 -c 'from pathlib import Path; Path("source.bin").write_bytes(bytes(range(256))*128+b"\x00\xff\x7f")'
ln -s source.bin linkname
ln source.bin alias.bin
mkdir directory
configs=(sys-byte sys-buffer-128 sys-buffer-1024 sys-buffer-8192 sys-buffer-65536 stdio-char stdio-buffer-128 stdio-buffer-1024 stdio-buffer-8192 stdio-buffer-65536)
method_for() {
    case "$1" in
        sys-buffer-*|stdio-buffer-*) printf '%s %s' "${1%-*}" "${1##*-}" ;;
        *) printf '%s' "$1" ;;
    esac
}
vg_count=0
vg() {
    local name=$1 expected=$2 rc=0 log
    shift 2
    log="vg-${name}.log"
    # Use standard stderr for Valgrind diagnostics to avoid an inherited log FD.
    valgrind --leak-check=full --show-leak-kinds=all --errors-for-leak-kinds=all \
        --track-fds=yes --error-exitcode=99 --log-fd=2 "$@" >"vg-${name}.out" 2>"$log" || rc=$?
    if [[ $rc != "$expected" ]] || ! grep -Eq 'ERROR SUMMARY: 0 errors from 0 contexts' "$log" || \
       ! grep -Fq 'All heap blocks were freed -- no leaks are possible' "$log" || \
       ! grep -Eq 'FILE DESCRIPTORS: 3 open \(3 std\) at exit' "$log"; then
        echo "[FAIL] Valgrind: $name (exit $rc, expected $expected)" >&2
        cat "$log" >&2
        return 1
    fi
    if [[ $expected != 0 ]] && ! grep -Eq '^(mycat_bench:|myreadlink:|Usage:)' "$log"; then
        echo "[FAIL] Missing error diagnostic: $name" >&2
        return 1
    fi
    printf '[PASS] Valgrind: %s | 0 errors | 0 heap leaks | 3 standard FDs\n' "$name"
    vg_count=$((vg_count + 1))
}

echo '========== VALGRIND: ALL COPY CONFIGURATIONS =========='
for config in "${configs[@]}"; do
    method=$(method_for "$config")
    vg "$config" 0 "$BIN" -c "mycat_bench source.bin vg-copy.bin $method"
    cmp source.bin vg-copy.bin
done
vg all-configs 0 "$BIN" -c 'mycat_bench source.bin vg-all'
for config in "${configs[@]}"; do cmp source.bin "vg-all.$config"; done

echo '========== VALGRIND: ERROR AND RESOURCE PATHS =========='
vg missing-source 1 "$BIN" -c 'mycat_bench missing.bin output.bin sys-byte'
vg directory-source 1 "$BIN" -c 'mycat_bench directory output.bin sys-byte'
vg missing-parent 1 "$BIN" -c 'mycat_bench source.bin missingdir/output.bin stdio-buffer 128'
vg same-inode 1 "$BIN" -c 'mycat_bench source.bin alias.bin sys-buffer 8192'
vg symlink-target 1 "$BIN" -c 'mycat_bench source.bin linkname stdio-char'
vg invalid-buffer 1 "$BIN" -c 'mycat_bench source.bin output.bin sys-buffer 999'
vg readlink 0 "$BIN" -c 'myreadlink linkname'
[[ $(cat vg-readlink.out) == source.bin ]]
vg invalid-readlink 1 "$BIN" -c 'myreadlink source.bin'
vg unlink-open 0 "$WORK/unlink_test" "$WORK/unlink-sample"
[[ ! -e unlink-sample && ! -L unlink-sample ]]

echo '========== STRACE: FILE READ/WRITE COUNTS =========='
# -yy annotates descriptors with the file paths; filter out loader and stdout I/O.
printf '%-22s %10s %10s\n' 'Method' 'read' 'write'
for config in sys-byte sys-buffer-8192 stdio-char stdio-buffer-8192; do
    method=$(method_for "$config")
    strace -yy -e trace=read,write -o "trace-$config.log" \
        "$BIN" -c "mycat_bench source.bin trace-copy.bin $method"
    cmp source.bin trace-copy.bin
    reads=$(awk '/^read\([0-9]+<[^>]*\/source\.bin>/ {n++} END {print n+0}' "trace-$config.log")
    writes=$(awk '/^write\([0-9]+<[^>]*\/trace-copy\.bin>/ {n++} END {print n+0}' "trace-$config.log")
    printf '%-22s %10d %10d\n' "$config" "$reads" "$writes"
    [[ $reads -gt 0 && $writes -gt 0 ]]
    case "$config" in
        sys-byte) [[ $reads == 32772 && $writes == 32771 ]]; byte_reads=$reads; byte_writes=$writes ;;
        sys-buffer-8192) [[ $reads == 6 && $writes == 5 ]] ;;
        *) [[ $reads -lt $byte_reads && $writes -lt $byte_writes ]] ;;
    esac
done
echo '[PASS] Syscall counts and byte-for-byte copies'
echo '========== STAGE 6 SUMMARY =========='
printf '[SUCCESS] %d Valgrind checks, 4 Strace configurations, strict build passed\n' "$vg_count"
