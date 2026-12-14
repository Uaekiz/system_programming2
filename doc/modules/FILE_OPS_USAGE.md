# File Operations and I/O Benchmark — Usage Guide

Student 3: Yusuf Büyüktaş. This section is a proposed contribution to the shared project README. Implementation: [PR #3](https://github.com/Uaekiz/system_programming2/pull/3).

## Build and run

Use Linux (or Ubuntu under WSL2) with GCC and GNU Make. Run from the repository root after the file operations implementation is available (PR #3 must be merged, or use its implementation branch).

```bash
make clean
make CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'
./minishell
```

The shell also supports single-command execution: `./minishell -c "myumask"`.

## Supported built-ins

| Command | Example | Purpose |
| --- | --- | --- |
| `mylink source target` | `mylink original.txt hard.txt` | Create a hard link to an existing file. |
| `mysymlink target link_name` | `mysymlink original.txt symbolic.txt` | Create a symbolic link storing a target pathname. |
| `myreadlink link_name` | `myreadlink symbolic.txt` | Print the stored target pathname. |
| `mychmod mode file` | `mychmod 640 original.txt` | Change permissions using octal notation. |
| `myumask [mask]` | `myumask 027` | Set the current shell's creation mask; omit the argument to display it. |
| `myunlink file` | `myunlink hard.txt` | Remove a file name from its directory. |
| `mycat_bench source target_prefix` | `mycat_bench original.txt copy` | Run all ten copy configurations and verify output. |

## Safe usage examples

Run the following in Bash from the repository root after building. Examples run in a temporary directory and do not overwrite existing project files.

```bash
BIN="$(pwd -P)/minishell"
(
    set -e
    WORK=$(mktemp -d)
    trap 'rm -rf -- "$WORK"' EXIT
    cd "$WORK"
    printf 'POSIX file operations\n' > original.txt
    "$BIN" -c 'mylink original.txt hard.txt'
    "$BIN" -c 'mysymlink original.txt symbolic.txt'
    "$BIN" -c 'myreadlink symbolic.txt'
    "$BIN" -c 'mychmod 640 original.txt'
    ls -li original.txt hard.txt symbolic.txt
    "$BIN" -c 'myunlink hard.txt'
    test -f original.txt
    printf 'myumask 027\ntouch masked.txt\nmyumask\nexit\n' | "$BIN"
    stat -c '%a %n' masked.txt
)
```

The hard link shares the original inode; changing its permissions is visible through both names. The symbolic link stores `original.txt`. Unlinking the hard link does not remove the surviving original name. Under ordinary permissions without a default ACL, `masked.txt` has mode `640`. To observe `myumask` affecting subsequent commands, set it and create the file in the same shell session; separate `-c` invocations do not share process state.

## Copy benchmark

Four methods and ten configurations are available:

| Method | Single-mode selector | Transfer sizes (bytes) |
| --- | --- | --- |
| A: system calls, byte-level | `sys-byte` | 1 |
| B: system calls, buffered | `sys-buffer BUFFER` | 128, 1024, 8192, 65536 |
| C: stdio, character-level | `stdio-char` | 1 character |
| D: stdio, buffered | `stdio-buffer BUFFER` | 128, 1024, 8192, 65536 |

Functional example (small source; not the academic E4 experiment):

```bash
BIN="$(pwd -P)/minishell"
(
    set -e
    WORK=$(mktemp -d)
    trap 'rm -rf -- "$WORK"' EXIT
    cd "$WORK"
    printf 'copy test\n' > source.bin
    "$BIN" -c 'mycat_bench source.bin copy'
    for f in copy.*; do cmp source.bin "$f"; done
    "$BIN" -c 'mycat_bench source.bin single.bin sys-buffer 8192'
    cmp source.bin single.bin
)
```

The default command creates ten distinct files (e.g. `copy.sys-byte`, `copy.sys-buffer-8192`, `copy.stdio-char`, `copy.stdio-buffer-65536`). Single-mode syntax is `mycat_bench source target METHOD [BUFFER]`; compare single-mode output externally with `cmp`. Use only disposable targets: accepted existing regular target files are truncated before copying. Never use the source itself as the destination.

## Tests and experiment reproduction

From the repository root, as a non-root user, after the implementation is available:

```bash
make
bash tests/test_file_ops_stage5.sh
bash tests/test_file_ops_stage6.sh
```

Stage 5 runs functional, boundary and integration checks. Stage 6 requires GCC, Make, Python 3, Valgrind and Strace; it rebuilds the executable with strict compiler flags and checks memory, descriptors and system calls. These scripts use temporary directories. The standalone open-descriptor unlink demonstration is also exercised by the suites.

For the academic experiment, use a clean implementation checkout that includes (or has access to) the E4 harness. From that repository's root, run:

```bash
python3 experiments/e4/run_e4_benchmark.py
```

The harness needs the implementation and experiment files together; if they have not yet been merged together, use the standalone copy of the harness with an implementation checkout instead. It rebuilds the executable, uses a deterministic 20 MiB source, performs 30 timed copies, verifies every output and writes results under `~/e4-results/`. The results directory and repository must reside on the same filesystem.

See [E4 methodology and evidence](../../experiments/e4/README.md), [E4 report](../../experiments/e4/REPORT.md) and [technical design](FILE_OPERATIONS.md).

## Known limitations

- Permission and mask arguments are octal, not symbolic modes such as `u+x`.
- Hard links are constrained by filesystem rules; symbolic links can be dangling. `myunlink` does not remove directories.
- Benchmark output targets must be regular files; symbolic-link destinations, multiply linked targets and source/target inode aliases are rejected. Accepted targets are overwritten non-atomically; a failed copy can leave partial output. Source metadata is not preserved.
- The standard C library's internal buffering remains enabled. Application transfer size is not the same as libc's internal buffer size.
- E4 measures warm-cache copy execution including stdio flushing and close, not durable storage throughput (`fsync()` is not included).
- Individual module validation does not replace the shared final integration suite.
