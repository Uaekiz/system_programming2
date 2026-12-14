# Student 3 — File Operations and I/O Benchmark Demo

**Responsible student:** Yusuf Büyüktaş
**Project:** System Programming Term Project 2 — Mini-Shell
**Experimental baseline:** `0f3c2f9599f9ca8c321d6262fc9251c96e4f54ba`

This guide demonstrates the implementation from PR #3 and the archived E4 experiment. Run the commands in a normal Ubuntu/WSL Bash terminal. Do not run as root. Use the integrated `main` version for the final team demonstration after both contributions have been merged and retested.

## 1. Preparation

The following preparation works even before PR #3 is merged. From the documentation branch, create a detached worktree at the exact tested code revision. The original repository remains unchanged.

```bash
cd ~/projects/system_programming2
DOC_ROOT=$(pwd -P)
DEMO_ROOT=$(mktemp -d)
CODE_TREE="$DEMO_ROOT/code"
git worktree add --detach "$CODE_TREE" 0f3c2f9
make -C "$CODE_TREE" CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'
BIN="$CODE_TREE/minishell"
mkdir "$DEMO_ROOT/data"
cd "$DEMO_ROOT/data"
```

For the integrated final version, the same demonstrations can use a successfully built `minishell` and `tests/test_unlink_open.c` from `main` instead of the detached revision.

## 2. Demonstration: file and link operations (scenario 8)

```bash
printf 'POSIX file operations\n' > original.txt
"$BIN" -c 'mylink original.txt hard.txt'
ls -li original.txt hard.txt
"$BIN" -c 'mysymlink original.txt symbolic.txt'
"$BIN" -c 'myreadlink symbolic.txt'
ls -li symbolic.txt
"$BIN" -c 'mychmod 640 original.txt'
stat -c '%a %h %n' original.txt hard.txt
```

Expected: the two hard-link names have the same inode on the same file system and link count 2; permissions are 640 for both. The symbolic link has its own inode and stores `original.txt` as its target.

Demonstrate that the mask changes the state of a single mini-shell session:

```bash
printf 'myumask 027\ntouch masked.txt\nmkdir masked_dir\nmyumask\nexit\n' | "$BIN"
stat -c '%a %n' masked.txt masked_dir
```

Expected: `640 masked.txt` and `750 masked_dir`. The mask affects new objects, not existing files; the parent Bash mask is unchanged.

```bash
"$BIN" -c 'myunlink hard.txt'
stat -c '%h %n' original.txt
cat original.txt
"$BIN" -c 'myunlink symbolic.txt'
```

Expected: link count becomes 1 and the original data remains accessible. Removing a symbolic link does not remove its target.

Optional error example:

```bash
"$BIN" -c 'mychmod 999 original.txt'
echo "Exit status: $?"
```

Expected: descriptive error and exit status 1.

## 3. Demonstration: open descriptor after unlink (scenario 9)

```bash
gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror "$CODE_TREE/tests/test_unlink_open.c" -o unlink_test
./unlink_test unlink_sample
```

Show the observed sequence: `open()` → `write()` → initial link count 1 → `unlink()` → `lstat()` reports ENOENT → `fstat()` reports link count 0 → `lseek()` → `read()` and content comparison → `close()`.

Expected final line: `[SUCCESS] UNLINK OPEN FILE TEST PASSED`. The last close releases the remaining open reference; with no remaining links or open references, the file can be reclaimed. The test does not directly measure disk-block reclamation.

## 4. Demonstration: copy correctness (scenario 10)

A small source is used here only to show the commands quickly; it is not the official performance experiment.

```bash
head -c 65537 /dev/urandom > source.bin
"$BIN" -c 'mycat_bench source.bin out'
for f in out.*; do cmp source.bin "$f" && echo "[PASS] $f"; done
```

Expected: ten separate output files and ten successful comparisons. To show an individual configuration:

```bash
"$BIN" -c 'mycat_bench source.bin single.bin sys-buffer 8192'
cmp source.bin single.bin && echo '[PASS] 8 KiB copy'
```

For the full mandatory test, including a fresh 20 MiB copy in all ten configurations and verification of the archived measurements, run from the documentation repository:

```bash
cd "$DOC_ROOT"
bash tests/test_student3_required.sh "$CODE_TREE"
```

Expected final line: `[SUCCESS] Student 3 mandatory scenarios: 3/3 PASS`. The full test takes longer than the small live example. It checks recorded E4 measurements, not a new set of 30 timings.

## 5. E4 academic results

Open `experiments/e4/REPORT.md`, `summary.csv` and `buffer_performance.png` in VS Code. The official experiment used a 20 MiB source, four methods, ten configurations and three repetitions (30 verified measurements).

| Configuration | Mean real time (s) |
|---|---:|
| A: read/write, 1 B | 23.121847 |
| B: read/write, 128 B | 0.192642 |
| B: read/write, 1 KiB | 0.035479 |
| B: read/write, 8 KiB | 0.015740 |
| B: read/write, 64 KiB | 0.015967 |
| C: fgetc/fputc | 0.233345 |
| D: fread/fwrite, 128 B | 0.023764 |
| D: fread/fwrite, 1 KiB | 0.022615 |
| D: fread/fwrite, 8 KiB | 0.019139 |
| D: fread/fwrite, 64 KiB | 0.016741 |

- **RQ4:** libc buffering is particularly beneficial for small application-level transfers; large explicit buffers make direct system calls competitive.
- **H1 supported:** every buffered syscall configuration was faster than one-byte read/write; the 8 KiB configuration took about 1/1469 of the byte-level mean time.
- **H2 supported:** increasing buffers initially reduced time substantially; the 8-to-64 KiB change did not improve the observed mean. That small difference is not sufficient to establish a universal optimum.
- **Method:** external `time.perf_counter_ns()` and `resource.getrusage(RUSAGE_CHILDREN)` deltas; includes startup, open, copying, stdio flush, close and exit; excludes source generation, cache warming and verification.
- **Conditions:** Ubuntu 24.04.5 LTS on WSL2, ext4, i5-12500H, four visible logical CPUs, 8.7 GiB guest RAM, GCC 13.3.0, warm source cache, no fsync, three repetitions. All 30 copies passed size, byte and SHA-256 checks. These results are not durable physical disk throughput measurements.

For exact reproduction, follow `experiments/e4/README.md`. Running the full benchmark again is optional during the demo; new timings will vary.

## 6. Source code walkthrough in VS Code

Open the detached code worktree separately (or open the corresponding files in integrated main after merge):

```bash
code "$CODE_TREE"
```

| File / symbol | What to explain |
|---|---|
| `include/file_ops.h` | Seven command-handler prototypes; return 0 for success, nonzero for failure. |
| `src/shell.c` — `BUILTINS`, `execute_command` | Dispatch; `myumask` changes shell state; stateful redirection temporarily saves/restores descriptors. |
| `src/file_ops.c` — `parse_octal_mode` | Accept octal digits only, enforce maximum, prevent overflow. |
| `cmd_mylink`, `cmd_mysymlink`, `cmd_myunlink` | POSIX link and pathname semantics. |
| `cmd_myreadlink` | Start with a 256-byte buffer, grow if full, append NUL, free on success and failure. |
| `cmd_mychmod`, `cmd_myumask` | Permission bits versus process creation mask. |
| `CONFIGS`, `cmd_mycat_bench` | Four methods, ten configurations, all-method and single-method modes. |
| `write_all`, `copy_syscall` | Retry partial writes, handle EOF and errors; one-byte and buffered configurations share one algorithm. |
| `copy_stdio_char`, `copy_stdio_buffer` | `int` for fgetc/EOF, check stream errors and fwrite results. |
| `benchmark_copy` | Validate source/target, prevent source truncation via same inode, reject unsafe target types and hard-linked targets, transfer FD ownership using fdopen, fflush/ferror and cleanup. |
| `verify_copy` | Compare contents block by block and check stream errors. Single-method mode leaves verification to the external harness. |
| `tests/test_unlink_open.c` | Demonstrate missing directory entry but surviving open file reference. |

## 7. Likely viva questions

**Why do hard links share an inode?** A hard link is another directory entry referring to the same inode on the same file system. The file's contents and metadata are shared; the link count increases.

**Why can symbolic links be dangling?** They store a pathname rather than requiring a live reference to the target inode. Their target can be missing or on another file system.

**Why not print the `readlink()` result directly?** It does not append a NUL byte. The implementation allocates an extra byte and terminates the string explicitly after confirming it fits.

**Why use octal permissions?** Each octal digit represents three permission bits (read, write and execute). The parser rejects invalid digits and out-of-range values.

**Why must `myumask` run in the shell process?** The mask is per-process state and is inherited by children. Updating only a forked child would not change future file creation in the parent shell.

**What is the difference between chmod and umask?** chmod changes an existing object's permission bits; umask removes bits from the requested mode when a new object is created (subject to file-system behavior such as default ACLs).

**How is unlink different from close?** unlink removes a directory entry and reduces the inode's link count. close releases an open descriptor. The file may remain accessible through open references after its last name is removed.

**What if read/write transfers fewer bytes than requested?** Process the bytes actually returned by read; write_all loops over the unwritten portion. A zero read signals EOF; a zero write with remaining data or an error is treated as failure. Special EINTR retries are not implemented in this module.

**Why is fgetc stored in an int?** It must represent all unsigned-char values plus the distinct EOF sentinel. A char variable may confuse a legitimate byte with EOF.

**Why check fflush before fclose?** Buffered output may defer a write error. Explicit flushing checks pending writes before closing; fclose errors are also checked. fflush does not guarantee persistent disk storage.

**Why compare device and inode together?** Inode numbers are unique only within a file system. Comparing both avoids truncating an input through another hard-link pathname.

**Why is byte-level stdio faster than byte-level read/write?** libc buffers data, so many character operations can share fewer kernel calls. Direct one-byte read/write repeatedly crosses the user/kernel boundary.

**Why is 64 KiB not clearly faster than 8 KiB?** Once syscall overhead is reduced, other costs and run-to-run variation dominate. Three repetitions and close means do not establish a universal winner.

**Why are some user CPU times zero?** CPU accounting granularity can round short measurements to zero; the process still executed user-space instructions.

**What do real, user and system time measure?** Real is elapsed wall time, user is CPU time in user mode, and system is CPU time in kernel mode charged to the process.

**How did you test resource management?** The earlier implementation passed 62 functional/boundary/integration checks, 20 Valgrind checks and four Strace checks. In the tested cases, Valgrind reported no memory leaks/errors and only the three standard descriptors at exit. Strace showed fewer read/write calls for buffered configurations. This is evidence for tested paths, not a proof of every possible path.

## 8. Cleanup

Close the temporary VS Code workspace and leave its directories before removal:

```bash
cd "$DOC_ROOT"
make -C "$CODE_TREE" clean
git worktree remove "$CODE_TREE"
rm -rf -- "$DEMO_ROOT/data"
rmdir "$DEMO_ROOT"
git status --short
```

The final team demo should also run the shared test suite on the merged main branch. This guide is a Student 3 contribution, not a replacement for the joint final validation.
