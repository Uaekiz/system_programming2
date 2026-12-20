# System Programming Project 2 — POSIX Mini-Shell, Directory/Inode Analysis & I/O Benchmark

A modular, C11/POSIX-compliant command-line shell (`minishell`) and filesystem analysis toolkit developed for the **System Programming** course. The project integrates custom process management, left-to-right I/O redirection, iterative directory/inode analysis, POSIX link and permission utilities, and a multi-method I/O buffering benchmark suite.

## Team Members & Module Ownership

| Role | Student | Module | Primary Files | Experiments & Scenarios |
| :--- | :--- | :--- | :--- | :--- |
| **Student 1** | Umut Arda Ekiz | Mini-Shell Core & Redirection | `src/main.c`, `src/shell.c`, `src/redirection.c`, `include/shell.h`, `include/redirection.h` | Scenarios 1–5, **E1** (RQ1, H4) |
| **Student 2** | Ahmet Hilmi Güler | Directory Listing & Inode Analysis | `src/dir_manager.c`, `include/dir_manager.h` | Scenarios 6–7, **E2 & E3** (RQ2, RQ3, H3) |
| **Student 3** | Yusuf Büyüktaş | File/Link Operations & I/O Benchmark | `src/file_ops.c`, `include/file_ops.h`, `tests/test_unlink_open.c` | Scenarios 8–10, **E4** (RQ4, H1, H2) |

---

## Prerequisites

- **Core build & runtime:** Linux / WSL2, `gcc` (C11, POSIX.1-2008), `make`, standard POSIX utilities (`cmp`, `timeout`)
- **Automated test & resource validation:** `bash`, `python3`, `valgrind`, `strace`
- **Experiment chart regeneration (optional):** `python3-matplotlib`

On Ubuntu/Debian:
```bash
sudo apt update && sudo apt install -y gcc make python3 python3-matplotlib valgrind strace
```

---

## Building the Project

From the repository root:

```bash
# Standard build (produces ./minishell)
make

# Strict warning-as-error build (0 errors, 0 warnings)
make clean && make CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'

# Remove build artifacts
make clean
```

---

## Usage

`minishell` supports both interactive/scripted loop mode and single-command mode (`-c`).

```bash
# Interactive mode
./minishell

# Single-command execution mode
./minishell -c "echo 'hello world' > out.txt"
```

### Supported Redirection Operators (Applied Left-to-Right)

| Operator | Behaviour |
| :--- | :--- |
| `< file` | Redirect standard input (`FD 0`) from `file` |
| `> file` | Redirect standard output (`FD 1`) to `file` (create/truncate) |
| `>> file` | Redirect standard output (`FD 1`) to `file` (create/append) |
| `2> file` | Redirect standard error (`FD 2`) to `file` |
| `2>&1`, `N>&M` | Duplicate open file description of `FD M` onto `FD N` at the current step |
| `N> file`, `N>> file`, `N< file` | Redirect arbitrary file descriptor `N` (e.g., `3>`, `9>`) |

```text
minishell> echo "first line" > out.txt
minishell> echo 'second line' >> out.txt
minishell> cat < out.txt

# Left-to-right ordering contrast (RQ1 / H4)
minishell> sh -c 'echo OUT; echo ERR >&2' > both.txt 2>&1
minishell> sh -c 'echo OUT; echo ERR >&2' 2>&1 > only_out.txt

# Custom file descriptors
minishell> sh -c 'echo FD3 >&3; echo FD9 >&9' 3> fd3.txt 9> fd9.txt
```

### Supported Built-in Commands

| Command | Usage | Description |
| :--- | :--- | :--- |
| `cd` | `cd [dir]` | Change shell working directory (defaults to `$HOME`). |
| `exit` | `exit [code]` | Exit the shell with the last status or specified numeric code. |
| `myls` | `myls [-F] [path]` | Sorted directory listing using `lstat()`; `-F` appends `/` (dir), `@` (symlink), `*` (executable). |
| `mydu` | `mydu [-n] [path]` | Iterative recursive logical size (`st_size`) with `(st_dev, st_ino)` hard-link deduplication (`-n` disables file inode tracking for E3). |
| `mylink` | `mylink source target` | Create a hard link (`link()`). |
| `mysymlink` | `mysymlink target link_name` | Create a symbolic link (`symlink()`). |
| `myreadlink` | `myreadlink link_name` | Print the target stored inside a symbolic link (`readlink()`). |
| `mychmod` | `mychmod octal_mode file` | Change permissions using an octal mode up to `07777` (`chmod()`). |
| `myumask` | `myumask [octal_mask]` | Display or update the shell's file creation mask (`umask()`, up to `0777`). |
| `myunlink` | `myunlink file` | Remove a directory entry (`unlink()`). |
| `mycat_bench` | `mycat_bench src prefix` or `mycat_bench src dst METHOD [BUF]` | Copy files across 4 I/O methods (`sys-byte`, `sys-buffer`, `stdio-char`, `stdio-buffer`) and 4 buffer sizes (`128`, `1024`, `8192`, `65536` B). |

```text
# Directory and inode analysis
minishell> myls -F src > listing.txt
minishell> mydu /tmp/test_tree
minishell> mydu -n /tmp/test_tree

# File/link operations and stateful umask
minishell> myumask 027
minishell> mylink original.txt hard.txt
minishell> mysymlink original.txt sym.txt
minishell> myreadlink sym.txt
minishell> mychmod 640 original.txt
minishell> myunlink hard.txt

# I/O benchmark (all 10 verified configurations or single configuration)
minishell> mycat_bench input.bin out_prefix
minishell> mycat_bench input.bin copy.bin sys-buffer 8192
```

---

## Automated Testing

Run the unified test suite as a normal (non-root) user:

```bash
./tests/test_suite.sh
```

The master runner enforces `LC_ALL=C` and `umask 022`, compiles with `-Werror`, and executes all **7 integrated test groups**:
1. `tests/test_student1_required.sh` — Mandatory Scenarios 1–5 (external execution, `>`, `>>`, `<`, H4 ordering, `3>`/`9>`, syntax recovery)
2. `tests/test_student2_required.sh` — Mandatory Scenarios 6–7 (`myls -F`, `mydu` vs. `mydu -n`, symlink loops, `chmod 000`, `ulimit -n 16` deep traversal)
3. `tests/test_student3_required.sh` — Mandatory Scenarios 8–10 (all 6 file/link built-ins, `test_unlink_open.c`, 20 MiB benchmark verification & archived E4 consistency)
4. `tests/test_shell_resources.sh` — 18 Valgrind leak/FD checks for `shell.c` and `redirection.c`
5. `tests/test_dir_resources.sh` — 18 Valgrind leak/`DIR*`/FD checks for `dir_manager.c`
6. `tests/test_file_ops_stage5.sh` — 62 functional, boundary, permission, and integration checks for `file_ops.c`
7. `tests/test_file_ops_stage6.sh` — 20 Valgrind checks and 4 `strace` syscall-count verifications for `file_ops.c`

---

## Reproducing Experiments (E1–E4)

All experiments archive their raw data, summary tables, build/environment metadata, charts, and individual reports under `experiments/`:

| Experiment | Research Scope | Reproduction Command | Archived Outputs |
| :--- | :--- | :--- | :--- |
| **E1** | RQ1, H4 — Redirection ordering | `bash experiments/e1/run_e1.sh && python3 experiments/e1/plot_e1.py` | `experiments/e1/` (`e1_raw.csv`, `e1_results.csv`, `e1_redirection_routing.png`, `REPORT.md`) |
| **E2 & E3** | RQ2, RQ3, H3 — Traversal scaling & hard-link double counting | `bash experiments/e2_e3/run_e2_e3.sh && python3 experiments/e2_e3/plot_e2_e3.py` | `experiments/e2_e3/` (`e2_raw.csv`, `e2_summary.csv`, `e3_summary.csv`, PNG charts, `REPORT.md`) |
| **E4** | RQ4, H1, H2 — Syscall vs. stdio I/O buffering (20 MiB) | `python3 experiments/e4/run_e4_benchmark.py` (see `experiments/e4/README.md`) | `experiments/e4/` (`raw.csv`, `summary.csv`, `buffer_performance.png`, `REPORT.md`) |

---

## Repository Structure

```text
.
├── Makefile
├── README.md
├── include/
│   ├── dir_manager.h
│   ├── file_ops.h
│   ├── redirection.h
│   └── shell.h
├── src/
│   ├── main.c
│   ├── shell.c
│   ├── redirection.c
│   ├── dir_manager.c
│   └── file_ops.c
├── tests/
│   ├── test_suite.sh
│   ├── test_student1_required.sh
│   ├── test_student2_required.sh
│   ├── test_student3_required.sh
│   ├── test_shell_resources.sh
│   ├── test_dir_resources.sh
│   ├── test_file_ops_stage5.sh
│   ├── test_file_ops_stage6.sh
│   └── test_unlink_open.c
├── experiments/
│   ├── e1/
│   ├── e2_e3/
│   └── e4/
└── doc/
    ├── Project_Report.pdf
    └── modules/
        ├── SHELL_REDIRECTION.md
        ├── DIR_MANAGER.md
        ├── FILE_OPERATIONS.md
        ├── FILE_OPS_USAGE.md
        └── FILE_OPS_DEMO.md
```

---

## Known Limitations

- **Shell grammar scope:** Pipelines (`|`), background jobs (`&`), wildcard globbing (`*`), and environment variable expansion (`$VAR`) are intentionally outside project scope.
- **Logical vs. physical size:** `mydu` accumulates logical file sizes (`st_size`) rather than allocated disk blocks (`st_blocks * 512`), which may differ for sparse files.
- **Path-walk scaling:** `mydu` resolves paths via `lstat(full_path)` within the course POSIX API scope rather than directory-relative `fstatat()`, causing $O(\text{files} \times \text{depth})$ VFS lookup cost on very deep trees.
- **Benchmark cache & durability policy:** E2 and E4 timings are collected under warm-cache WSL2 `ext4` conditions without `fsync()`, measuring OS/page-cache I/O rather than durable physical storage throughput. `mycat_bench` does not preserve source metadata or retry `EINTR`.