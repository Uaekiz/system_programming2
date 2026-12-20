#!/usr/bin/env bash
set -u

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v valgrind >/dev/null 2>&1; then
    echo "ERROR: valgrind is not installed. Install with: sudo apt-get install -y valgrind" >&2
    exit 1
fi

TMPDIR="$(mktemp -d)"
NOACCESS_DIR="$TMPDIR/tree/no_access"
PASS_COUNT=0
FAIL_COUNT=0

cleanup() {
    if [ -d "$NOACCESS_DIR" ]; then
        chmod 755 "$NOACCESS_DIR" 2>/dev/null || true
    fi
    rm -rf "$TMPDIR"
}
trap cleanup EXIT

echo "=== [1/3] Strict Build Check (-Wall -Wextra -Wpedantic -Werror) ==="
make clean >/dev/null
if ! make CFLAGS="-std=c11 -Wall -Wextra -Wpedantic -Werror -g -Iinclude"; then
    echo "FAIL: Strict build failed."
    exit 1
fi
echo "PASS: minishell built with 0 errors and 0 warnings."

echo "=== [2/3] Preparing Isolated Test Tree ($TMPDIR) ==="
TREE="$TMPDIR/tree"
mkdir -p "$TREE/sub_a/sub_b" "$NOACCESS_DIR"
dd if=/dev/zero of="$TREE/regular.bin" bs=1024 count=2 status=none
dd if=/dev/zero of="$TREE/sub_a/exec.sh" bs=1024 count=1 status=none
chmod +x "$TREE/sub_a/exec.sh"
ln "$TREE/regular.bin" "$TREE/sub_a/hardlink.bin"
ln "$TREE/regular.bin" "$TREE/sub_a/sub_b/hardlink2.bin"
ln -s "$TREE/regular.bin" "$TREE/symlink_file"
ln -s "$TREE" "$TREE/sub_a/symlink_loop"
chmod 000 "$NOACCESS_DIR"

DEEP="$TMPDIR/deep"
CUR="$DEEP"
mkdir -p "$CUR"
for i in $(seq 1 60); do
    CUR="$CUR/d$i"
    mkdir "$CUR"
done
printf "leaf-data\n" > "$CUR/leaf.txt"

run_valgrind_case() {
    local name="$1"
    local cmds="$2"
    local log_file="$TMPDIR/vg_${PASS_COUNT}_${FAIL_COUNT}.log"

    printf "%s\nexit\n" "$cmds" | valgrind \
        --leak-check=full \
        --show-leak-kinds=all \
        --errors-for-leak-kinds=all \
        --track-fds=yes \
        --error-exitcode=99 \
        ./minishell >/dev/null 2>"$log_file"
    local rc=$?

    local fd_ok=0
    if grep -Eq "FILE DESCRIPTORS: 3 open \(3 std\) at exit" "$log_file"; then
        fd_ok=1
    fi

    local err_ok=0
    if grep -q "ERROR SUMMARY: 0 errors" "$log_file" \
       && grep -q "in use at exit: 0 bytes in 0 blocks" "$log_file"; then
        err_ok=1
    fi

    if [ "$rc" -ne 99 ] && [ "$fd_ok" -eq 1 ] && [ "$err_ok" -eq 1 ]; then
        echo "PASS: $name"
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        echo "FAIL: $name (rc=$rc, fd_ok=$fd_ok, err_ok=$err_ok)"
        cat "$log_file"
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

echo "=== [3/3] Integrated minishell Valgrind Memory & DIR*/FD Checks ==="
run_valgrind_case "01_myls_default"             "myls $TREE"
run_valgrind_case "02_myls_classify"            "myls -F $TREE"
run_valgrind_case "03_myls_subdir_classify"     "myls -F $TREE/sub_a"
run_valgrind_case "04_myls_single_file"         "myls -F $TREE/regular.bin"
run_valgrind_case "05_myls_single_symlink"      "myls -F $TREE/symlink_file"
run_valgrind_case "06_myls_nonexistent"         "myls -F $TREE/does_not_exist"
run_valgrind_case "07_myls_invalid_flag"        "myls -Z $TREE"
run_valgrind_case "08_myls_no_access_dir"       "myls -F $NOACCESS_DIR"
run_valgrind_case "09_mydu_with_hardlinks_err"  "mydu $TREE"
run_valgrind_case "10_mydu_no_inode_tracking"   "mydu -n $TREE"
run_valgrind_case "11_mydu_single_file"         "mydu $TREE/regular.bin"
run_valgrind_case "12_mydu_single_symlink"      "mydu $TREE/symlink_file"
run_valgrind_case "13_mydu_deep_60_levels"      "mydu $DEEP"
run_valgrind_case "14_mydu_nonexistent"         "mydu $TREE/does_not_exist"
run_valgrind_case "15_mydu_invalid_flag"        "mydu -x $TREE"
run_valgrind_case "16_myls_redirected_stdout"   "myls -F $TREE > $TMPDIR/ls_out.txt"
run_valgrind_case "17_mydu_redirected_both"     "mydu $TREE > $TMPDIR/du_out.txt 2> $TMPDIR/du_err.txt"
run_valgrind_case "18_multi_cmd_session"        "myls -F $TREE
mydu $TREE
mydu -n $TREE
mydu $DEEP"

echo "------------------------------------------------------------"
echo "Result: $PASS_COUNT PASS / $FAIL_COUNT FAIL (Total $((PASS_COUNT + FAIL_COUNT)))"

if [ "$FAIL_COUNT" -ne 0 ]; then
    exit 1
fi
exit 0