#!/usr/bin/env bash

# Integrated test suite for System Programming Project 2.
# Run from any directory using:
#   bash tests/test_suite.sh

set -Eeuo pipefail
export LC_ALL=C
umask 022

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT_DIR"

PASS_COUNT=0
FAIL_COUNT=0

run_test() {
    local test_name="$1"
    local test_script="$2"

    echo
    echo "============================================================"
    echo "RUNNING: $test_name"
    echo "============================================================"

    if bash "$test_script"; then
        echo "[PASS] $test_name"
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        local exit_code=$?
        echo "[FAIL] $test_name (exit code: $exit_code)" >&2
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

echo "============================================================"
echo "SYSTEM PROGRAMMING PROJECT 2 - INTEGRATED TEST SUITE"
echo "============================================================"

if [[ "$(id -u)" == "0" ]]; then
    echo "[FAIL] Run this test suite as a normal user, not root." >&2
    exit 1
fi

for tool in gcc make python3 timeout cmp; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "[FAIL] Required tool is missing: $tool" >&2
        exit 1
    fi
done

echo
echo "=== PRELIMINARY STRICT BUILD ==="

if make clean && make CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'; then
    echo "[PASS] Strict integrated build"
else
    echo "[FAIL] Strict integrated build" >&2
    exit 1
fi

run_test "Student 1 - Required Scenarios 1-5" \
    "tests/test_student1_required.sh"

run_test "Student 2 - Required Scenarios 6-7" \
    "tests/test_student2_required.sh"

run_test "Student 3 - Required Scenarios 8-10 and E4" \
    "tests/test_student3_required.sh"

run_test "Student 1 - Shell Resource Validation" \
    "tests/test_shell_resources.sh"

run_test "Student 2 - Directory Resource Validation" \
    "tests/test_dir_resources.sh"

run_test "Student 3 - File Operations Stage 5" \
    "tests/test_file_ops_stage5.sh"

run_test "Student 3 - File Operations Stage 6" \
    "tests/test_file_ops_stage6.sh"

echo
echo "============================================================"
echo "INTEGRATED TEST SUITE SUMMARY"
echo "============================================================"
echo "PASS: $PASS_COUNT"
echo "FAIL: $FAIL_COUNT"
echo "TOTAL: $((PASS_COUNT + FAIL_COUNT))"

if [[ "$FAIL_COUNT" -gt 0 ]]; then
    echo "[FAIL] Some test groups failed."
    exit 1
fi

echo "[SUCCESS] All integrated test groups passed."
exit 0
