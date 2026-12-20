#!/usr/bin/env bash
set -u

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TMPDIR="$(mktemp -d)"
NOACCESS_DIR="$TMPDIR/s7/no_access"
PASS=0
FAIL=0

cleanup() {
    [ -d "$NOACCESS_DIR" ] && chmod 755 "$NOACCESS_DIR" 2>/dev/null || true
    rm -rf "$TMPDIR"
}
trap cleanup EXIT

make >/dev/null

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }

# ------------------------------------------------------------------
# Scenario 6: myls -F (regular file, dir /, symlink @, exec *, alphabetical sort)
# ------------------------------------------------------------------
S6="$TMPDIR/s6"
mkdir -p "$S6/dir_alpha"
printf "hello\n" > "$S6/b_regular.txt"
printf "#!/bin/sh\n" > "$S6/a_exec.sh"
chmod +x "$S6/a_exec.sh"
ln -s "$S6/b_regular.txt" "$S6/c_link"

printf "myls -F %s > %s/s6_out.txt\nexit\n" "$S6" "$TMPDIR" | ./minishell >/dev/null 2>&1

EXPECTED_S6=$(printf "a_exec.sh*\nb_regular.txt\nc_link@\ndir_alpha/")
ACTUAL_S6="$(cat "$TMPDIR/s6_out.txt")"

if [ "$ACTUAL_S6" = "$EXPECTED_S6" ]; then
    pass "Scenario 6: myls -F classification (/, @, *) and alphabetical sorting"
else
    fail "Scenario 6: myls -F output does not match expected"
    echo "--- Expected ---"; echo "$EXPECTED_S6"
    echo "--- Actual ---"; echo "$ACTUAL_S6"
fi

# ------------------------------------------------------------------
# Scenario 7: mydu vs mydu -n (nested directories, hard links, symlink loop)
# ------------------------------------------------------------------
S7="$TMPDIR/s7"
mkdir -p "$S7/sub1/sub2" "$NOACCESS_DIR"
dd if=/dev/zero of="$S7/f1.bin" bs=1024 count=2 status=none          # 2048 B
dd if=/dev/zero of="$S7/sub1/f2.bin" bs=1024 count=3 status=none     # 3072 B
ln "$S7/f1.bin" "$S7/sub1/f1_hl1.bin"                                # +2048 B (hard link)
ln "$S7/f1.bin" "$S7/sub1/sub2/f1_hl2.bin"                           # +2048 B (hard link)
ln -s "$S7" "$S7/sub1/sub2/loop_to_root"                             # symlink dongusu
chmod 000 "$NOACCESS_DIR"

printf "mydu %s > %s/s7_on.txt 2> %s/s7_on.err\nexit\n" "$S7" "$TMPDIR" "$TMPDIR" | ./minishell >/dev/null 2>&1
printf "mydu -n %s > %s/s7_off.txt 2> %s/s7_off.err\nexit\n" "$S7" "$TMPDIR" "$TMPDIR" | ./minishell >/dev/null 2>&1

# Expected: ON = 5120 bytes (2048 + 3072), OFF = 9216 bytes (5120 + 2*2048)
if grep -q "Total logical size: 5120 bytes" "$TMPDIR/s7_on.txt" \
   && grep -q "Hard-links skipped: 2" "$TMPDIR/s7_on.txt" \
   && grep -q "Errors: 1" "$TMPDIR/s7_on.txt" \
   && grep -q "Permission denied" "$TMPDIR/s7_on.err"; then
    pass "Scenario 7a: mydu (inode ON = 5120 B, 2 hard links skipped, symlink loop safe, chmod 000 recovery)"
else
    fail "Scenario 7a: mydu (inode ON) did not match expected output"
    cat "$TMPDIR/s7_on.txt"; cat "$TMPDIR/s7_on.err"
fi

if grep -q "Total logical size: 9216 bytes" "$TMPDIR/s7_off.txt" \
   && grep -q "Hard-links skipped: 0" "$TMPDIR/s7_off.txt"; then
    pass "Scenario 7b: mydu -n (inode OFF = 9216 B, hard-link double counting confirmed)"
else
    fail "Scenario 7b: mydu -n (inode OFF) did not match expected output"
    cat "$TMPDIR/s7_off.txt"
fi

# ------------------------------------------------------------------
# Additional boundary check: bounded DIR* on deep tree (ulimit -n 16, 40 levels)
# ------------------------------------------------------------------
DEEP="$TMPDIR/deep40"
CUR="$DEEP"
mkdir -p "$CUR"
for i in $(seq 1 40); do
    CUR="$CUR/d$i"
    mkdir "$CUR"
done
printf "abc\n" > "$CUR/leaf.txt" # 4 bytes

(ulimit -n 16 && printf "mydu %s > %s/deep.txt 2> %s/deep.err\nexit\n" "$DEEP" "$TMPDIR" "$TMPDIR" | ./minishell >/dev/null 2>&1)

if grep -q "Total logical size: 4 bytes" "$TMPDIR/deep.txt" \
   && grep -q "Directories: 41" "$TMPDIR/deep.txt" \
   && grep -q "Errors: 0" "$TMPDIR/deep.txt"; then
    pass "Scenario 7c: bounded DIR* on deep tree (ulimit -n 16, 41 directories, 0 errors)"
else
    fail "Scenario 7c: deep directory traversal failed under ulimit -n 16"
    cat "$TMPDIR/deep.txt"; cat "$TMPDIR/deep.err"
fi

echo "------------------------------------------------------------"
echo "Summary: $PASS PASS / $FAIL FAIL"
[ "$FAIL" -eq 0 ]