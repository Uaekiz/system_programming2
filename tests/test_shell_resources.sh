#!/usr/bin/env bash
# Student 1 (Step 3 Closure): Memory and File Descriptor validation on integrated minishell.
# Verifies strict warning-free build and Valgrind leak/FD checks across shell,
# quote parsing, redirections, syntax-error recovery, and redirected builtins.
set -Eeuo pipefail
export LC_ALL=C
umask 022

ROOT=$(pwd -P)
BIN="$ROOT/minishell"

[[ -f "$ROOT/Makefile" && -f "$ROOT/src/shell.c" && -f "$ROOT/src/redirection.c" ]] || {
    echo '[FAIL] Run from the repository root.' >&2
    exit 1
}
[[ $(id -u) != 0 ]] || {
    echo '[FAIL] Run as a normal user, not root.' >&2
    exit 1
}
for tool in gcc make valgrind grep cmp; do
    command -v "$tool" >/dev/null || { echo "[FAIL] Missing required tool: $tool" >&2; exit 1; }
done

WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
trap 'echo "[FAIL] line $LINENO: $BASH_COMMAND" >&2' ERR

echo '========== STRICT INTEGRATED BUILD =========='
make clean
make CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'
echo '[PASS] Warning-free full build (-Wall -Wextra -Wpedantic -Werror)'

cd "$WORK"

# Test fixtures
mkdir -p subdir sampledir/nested
printf 'hello file\n' > sampledir/regfile
printf '#!/bin/sh\necho ok\n' > sampledir/execfile
chmod 755 sampledir/execfile
ln -s regfile sampledir/sym

vg_count=0

check_valgrind_log() {
    local name=$1 expected=$2 rc=$3 log=$4
    if [[ "$rc" != "$expected" ]] || \
       ! grep -Eq 'ERROR SUMMARY: 0 errors from 0 contexts' "$log" || \
       ! grep -Fq 'All heap blocks were freed -- no leaks are possible' "$log" || \
       ! grep -Eq 'FILE DESCRIPTORS: 3 open( \(3 std\))? at exit' "$log"; then
        echo "[FAIL] Valgrind check failed: $name (exit=$rc, expected=$expected)" >&2
        cat "$log" >&2
        return 1
    fi
    printf '[PASS] Valgrind: %-28s | exit=%-3s | 0 errors | 0 leaks | 3 std FDs\n' "$name" "$rc"
    vg_count=$((vg_count + 1))
}

vg_cmd() {
    local name=$1 expected=$2 rc=0
    shift 2
    local out="vg-${name}.out"
    local log="vg-${name}.log"
    valgrind --leak-check=full --show-leak-kinds=all --errors-for-leak-kinds=all \
        --track-fds=yes --error-exitcode=99 --log-fd=2 \
        "$@" >"$out" 2>"$log" || rc=$?
    check_valgrind_log "$name" "$expected" "$rc" "$log"
}

vg_stdin() {
    local name=$1 expected=$2 script_content=$3 rc=0
    local in_file="vg-${name}.in"
    local out="vg-${name}.out"
    local log="vg-${name}.log"
    printf '%s' "$script_content" > "$in_file"
    valgrind --leak-check=full --show-leak-kinds=all --errors-for-leak-kinds=all \
        --track-fds=yes --error-exitcode=99 --log-fd=2 \
        "$BIN" <"$in_file" >"$out" 2>"$log" || rc=$?
    check_valgrind_log "$name" "$expected" "$rc" "$log"
}

echo '========== VALGRIND: EXTERNAL COMMANDS & QUOTING =========='
vg_cmd external-cmd 0 "$BIN" -c 'echo hello world'
[[ "$(cat vg-external-cmd.out)" == "hello world" ]]

vg_cmd quoted-args 0 "$BIN" -c "printf '%s|%s|%s|%s\n' \"hello world\" 'a > b' '' \"q\\\"ok\""
[[ "$(cat vg-quoted-args.out)" == 'hello world|a > b||q"ok' ]]

echo '========== VALGRIND: REDIRECTIONS & ORDERING =========='
vg_stdin basic-redirs-loop 0 $'\n   \necho first > basic.txt\necho second >> basic.txt\ncat < basic.txt\nexit 0\n'
[[ "$(cat vg-basic-redirs-loop.out)" == $'first\nsecond' ]]

vg_cmd redir-order-a 0 "$BIN" -c "sh -c 'echo OUT_A; echo ERR_A >&2' > order_a.txt 2>&1"
grep -Fxq 'OUT_A' order_a.txt
grep -Fxq 'ERR_A' order_a.txt

vg_cmd redir-order-b 0 "$BIN" -c "sh -c 'echo OUT_B; echo ERR_B >&2' 2>&1 > order_b.txt"
grep -Fxq 'OUT_B' order_b.txt
! grep -Fxq 'ERR_B' order_b.txt
grep -Fxq 'ERR_B' vg-redir-order-b.out

vg_cmd redir-fd-3-9 0 "$BIN" -c "sh -c 'echo FD3_OK >&3; echo FD9_OK >&9' 3> fd3.txt 9> fd9.txt"
[[ "$(cat fd3.txt)" == "FD3_OK" && "$(cat fd9.txt)" == "FD9_OK" ]]

echo '========== VALGRIND: SYNTAX ERRORS, FAILURES & RECOVERY =========='
vg_stdin syntax-recovery-eof 0 $'echo "unclosed double\necho \'unclosed single\necho hi >\necho hi 2>&\necho hi 2>&abc\n> only_file.txt\necho RECOVERED\n'
[[ "$(cat vg-syntax-recovery-eof.out)" == "RECOVERED" ]]

vg_cmd syntax-error-quote 2 "$BIN" -c 'echo "unclosed'
vg_cmd syntax-error-redir 2 "$BIN" -c 'echo test >'
vg_cmd cmd-not-found 127 "$BIN" -c 'nonexistent_command_xyz_9876'
vg_cmd redir-open-fail 1 "$BIN" -c 'cat < nonexistent_input_file.txt'
vg_cmd redir-dir-fail 1 "$BIN" -c 'echo fail > missing_dir/out.txt'

echo '========== VALGRIND: REDIRECTED BUILTINS (myumask, cd, myls, mydu) =========='
vg_stdin builtin-myumask-redir 0 $'myumask 027 > umask.out\ntouch masked_file\nmyumask > umask_check.out\nexit 0\n'
[[ "$(stat -c %a masked_file)" == "640" ]]
grep -Fxq '0027' umask_check.out

vg_stdin builtin-myumask-multi-fail 0 $'myumask 022 > u1.out 2> u2.err 3> u3.out\nmyumask 077 > missing_dir/fail.out\nmyumask > u_after.out\nexit 0\n'
grep -Fxq '0022' u_after.out

vg_stdin builtin-cd-redir 0 $'cd subdir > cd.out 2> cd.err\npwd > pwd.out\nexit 0\n'
[[ "$(cat subdir/pwd.out)" == "$WORK/subdir" ]]

vg_cmd builtin-myls-redir 0 "$BIN" -c 'myls -F sampledir > ls.out'
grep -Fxq 'execfile*' ls.out
grep -Fxq 'nested/' ls.out
grep -Fxq 'regfile' ls.out
grep -Fxq 'sym@' ls.out

vg_cmd builtin-mydu-redir 0 "$BIN" -c 'mydu sampledir > du.out 2>&1'
grep -Fq 'Total logical size:' du.out

vg_stdin exit-custom-code 42 $'exit 42\n'

echo '========== STEP 3 SUMMARY (STUDENT 1) =========='
printf '[SUCCESS] %d/18 Valgrind checks passed (0 errors, 0 heap leaks, 3 std FDs)\n' "$vg_count"
