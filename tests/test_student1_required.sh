#!/usr/bin/env bash
# Student 1 contribution: mandatory scenarios 1 to 5.
# Usage: bash tests/test_student1_required.sh
set -Eeuo pipefail
export LC_ALL=C
umask 022

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
BIN="$ROOT/minishell"

[[ -f "$ROOT/Makefile" && -f "$ROOT/src/shell.c" && -f "$ROOT/src/redirection.c" ]] || {
    echo '[FAIL] Run from the repository tree.' >&2
    exit 1
}

make -C "$ROOT" >/dev/null

WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
scenario=setup
trap 'printf "[FAIL] Scenario %s, line %s: %s\n" "$scenario" "$LINENO" "$BASH_COMMAND" >&2' ERR
cd "$WORK"

# Small POSIX C helper using raw write() on FD 1, 2, 3, and 9 (no stdio buffering ambiguity)
cat << 'CEOF' > fd_probe.c
#include <string.h>
#include <unistd.h>

static void write_str(int fd, const char *s) {
    size_t len = strlen(s);
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, s + off, len - off);
        if (n <= 0) {
            return;
        }
        off += (size_t)n;
    }
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--fds") == 0) {
        write_str(1, "OUT_STD\n");
        write_str(3, "OUT_FD3\n");
        write_str(9, "OUT_FD9\n");
        return 0;
    }
    write_str(1, "STDOUT_LINE\n");
    write_str(2, "STDERR_LINE\n");
    return 0;
}
CEOF
gcc -std=c11 -Wall -Wextra -Wpedantic -Werror fd_probe.c -o fd_probe

# ------------------------------------------------------------------
# Scenario 1: External command execution, quoting, empty lines, waitpid
# ------------------------------------------------------------------
scenario=1
echo '========== SCENARIO 1: EXTERNAL COMMAND & WAITPID =========='
t0=$(date +%s)
printf '\n   \nsh -c "sleep 1; echo CHILD_DONE"\nprintf "%%s|%%s\\n" "hello world" '\''a > b'\''\nexit 0\n' \
    | "$BIN" > s1.out 2> s1.err
t1=$(date +%s)
[[ $((t1 - t0)) -ge 1 ]]
[[ "$(cat s1.out)" == $'CHILD_DONE\nhello world|a > b' ]]
[[ ! -s s1.err ]]
echo '[PASS] Scenario 1: external command execution, quoting, empty lines, and waitpid()'

# ------------------------------------------------------------------
# Scenario 2: Output truncate (>) and append (>>)
# ------------------------------------------------------------------
scenario=2
echo '========== SCENARIO 2: OUTPUT TRUNCATE (>) AND APPEND (>>) =========='
printf 'echo stale > out.txt\necho test > out.txt\necho more >> out.txt\nexit 0\n' \
    | "$BIN" > s2.out 2> s2.err
[[ "$(cat out.txt)" == $'test\nmore' ]]
[[ ! -s s2.out && ! -s s2.err ]]
echo '[PASS] Scenario 2: echo test > out.txt and echo more >> out.txt'

# ------------------------------------------------------------------
# Scenario 3: Standard input redirection (<)
# ------------------------------------------------------------------
scenario=3
echo '========== SCENARIO 3: INPUT REDIRECTION (<) =========='
printf 'line one\nline two\n' > input.txt
"$BIN" -c 'cat < input.txt' > s3.out 2> s3.err
cmp input.txt s3.out
[[ ! -s s3.err ]]
echo '[PASS] Scenario 3: cat < input.txt'

# ------------------------------------------------------------------
# Scenario 4: Redirection order (> out.txt 2>&1 vs 2>&1 > out.txt)
# ------------------------------------------------------------------
scenario=4
echo '========== SCENARIO 4: REDIRECTION ORDERING (H4) =========='
# Case A: > out_a.txt 2>&1 -> both stdout and stderr go to out_a.txt
"$BIN" -c "./fd_probe > out_a.txt 2>&1" > term_a.out 2> term_a.err
[[ "$(cat out_a.txt)" == $'STDOUT_LINE\nSTDERR_LINE' ]]
[[ ! -s term_a.out && ! -s term_a.err ]]

# Case B: 2>&1 > out_b.txt -> stderr goes to previous stdout (term_b.out), stdout goes to out_b.txt
"$BIN" -c "./fd_probe 2>&1 > out_b.txt" > term_b.out 2> term_b.err
[[ "$(cat out_b.txt)" == "STDOUT_LINE" ]]
[[ "$(cat term_b.out)" == "STDERR_LINE" ]]
[[ ! -s term_b.err ]]

# Also verify shell FDs remain unmodified after redirected commands
printf './fd_probe > isolated.txt 2> isolated.err\necho SHELL_FD_INTACT\nexit 0\n' \
    | "$BIN" > intact.out 2> intact.err
[[ "$(cat intact.out)" == "SHELL_FD_INTACT" && ! -s intact.err ]]
echo '[PASS] Scenario 4: > out.txt 2>&1 vs 2>&1 > out.txt and shell FD isolation'

# ------------------------------------------------------------------
# Scenario 5: Custom file descriptor redirection (3> and 9>) + recovery
# ------------------------------------------------------------------
scenario=5
echo '========== SCENARIO 5: CUSTOM FD REDIRECTION (3>, 9>) =========='
"$BIN" -c "./fd_probe --fds 3> fd3.txt 9> fd9.txt" > fd_std.out 2> fd_std.err
[[ "$(cat fd_std.out)" == "OUT_STD" ]]
[[ "$(cat fd3.txt)" == "OUT_FD3" ]]
[[ "$(cat fd9.txt)" == "OUT_FD9" ]]
[[ ! -s fd_std.err ]]

# Syntax error recovery without terminating shell
printf 'echo "unclosed\necho missing >\necho AFTER_SYNTAX_ERR\nexit 0\n' \
    | "$BIN" > rec.out 2> rec.err
[[ "$(cat rec.out)" == "AFTER_SYNTAX_ERR" && -s rec.err ]]
echo '[PASS] Scenario 5: 3> and 9> redirection and syntax-error recovery'

echo '[SUCCESS] Student 1 mandatory scenarios: 5/5 PASS'
