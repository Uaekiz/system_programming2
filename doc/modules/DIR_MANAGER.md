# Directory and Inode Analysis Module Documentation (`dir_manager`)

**Owner:** Student 2  
**Source Files:** `include/dir_manager.h`, `src/dir_manager.c`  
**Associated Tests and Experiments:** `tests/test_dir_resources.sh`, `tests/test_student2_required.sh`, `experiments/e2_e3/`

---

## 1. Module Overview and Interface Contract

The `dir_manager` module provides two built-in file system inspection commands integrated into `minishell`:

```c
int cmd_myls(int argc, char **argv);
int cmd_mydu(int argc, char **argv);
```

Both entry points return `0` on success and a non-zero exit code (`1`) on invalid arguments, access errors, or traversal failures, emitting path-specific diagnostics to `stderr`.

---

## 2. Key Design Decisions

### 2.1 Choosing `lstat()` over `stat()`
* Both `myls -F` and `mydu` inspect directory entry metadata via **`lstat()`** rather than `stat()`.
* Because `stat()` dereferences symbolic links, using it would misclassify symbolic links as their targets (preventing the `@` indicator in `myls -F`) and could trigger infinite directory cycles when a symbolic link points to an ancestor directory during `mydu`.
* Using `lstat()` examines the link entry itself: `myls -F` accurately appends `@` for `S_ISLNK`, and `mydu` skips symbolic links without following them.

### 2.2 `myls -F` Sorting and Dynamic Memory Management
* The `struct dirent *` pointer and `d_name` buffer returned by `readdir()` are only valid until the next `readdir()` or `closedir()` call.
* Therefore, every entry (excluding `.` and `..`) has its name copied to heap memory via `dup_string()`, its classification suffix determined via `lstat()` (`/` for directories, `@` for symbolic links, `*` for executable regular files), and stored in a dynamically resized `ls_entry_t` array.
* After `closedir()`, entries are sorted deterministically in lexicographical order using `qsort()` with `strcmp()`, printed to `stdout`, and released completely via `free_ls_entries()`.

### 2.3 `(st_dev, st_ino)` Hash Set Design (`inode_set_t`)
* On POSIX systems, a file's unique identity is defined by the **`(st_dev, st_ino)`** pair rather than `st_ino` alone, since distinct mounted file systems can share identical inode numbers.
* To avoid $O(N^2)$ linear scans on large directory trees, `dir_manager.c` implements an **open-addressed, dynamically resizing hash set** (`inode_set_t`, `70%` load-factor threshold, SplitMix64 mixing hash).
* `mydu` maintains two independent sets:
  1. `visited_dirs`: Prevents directory cycles and redundant traversals; **always active** even when `-n` is passed.
  2. `visited_files`: Deduplicates hard links among regular files (`S_ISREG`); selectively disabled by `mydu -n` to support the controlled Experiment E3 comparison.

### 2.4 Bounding Open `DIR*` Streams (`path_stack_t`)
* Naive recursive traversal keeps one `DIR*` stream (and underlying file descriptor) open per tree depth level, risking `EMFILE` (`RLIMIT_NOFILE` exhaustion) on deeply nested trees.
* Instead, `mydu` uses an iterative traversal backed by a dynamic path stack (`path_stack_t`):
  1. Open the current directory with `opendir()` and iterate over all entries via `readdir()`.
  2. Construct subdirectory paths dynamically with `join_path()` (avoiding fixed `PATH_MAX` buffer limits) and push unvisited subdirectories onto the stack.
  3. Close the current stream with **`closedir()`** before popping and descending into the next subdirectory.
* Consequently, regardless of tree depth (verified up to 500 levels and 40 levels under `ulimit -n 16`), at most **1 `DIR*` stream** is open at any point in time.

### 2.5 Error Handling and Partial Traversal Continuation
* Whenever `opendir()`, `readdir()`, `lstat()`, or `closedir()` fails (e.g., `EACCES` / `Permission denied`), the module logs the affected path along with `strerror(errno)` to `stderr`, increments `error_count`, and continues traversing all remaining accessible branches.
* Every normal and early-error control-flow path releases all heap allocations, hash sets, path stacks, and directory streams cleanly.

---

## 3. Usage Examples (Contribution to `README.md`)

```text
# List current or specified directory in sorted order with type indicators
minishell> myls -F
minishell> myls -F /tmp/test_tree

# Compute recursive logical size with hard-link deduplication (default)
minishell> mydu /tmp/test_tree

# Compute recursive logical size without hard-link deduplication (for E3)
minishell> mydu -n /tmp/test_tree

# Combine with shell redirection operators
minishell> myls -F /tmp/test_tree > listing.txt
minishell> mydu /tmp/test_tree > du_report.txt 2> du_errors.txt
```

**Sample `mydu` Output:**

```text
Target: /tmp/test_tree (inode tracking: ON)
Regular files: 2 | Hard-links skipped: 1 | Directories: 2 | Errors: 0
Total logical size: 2048 bytes (2.00 KiB)
```

---

## 4. Verification and Live Demonstration Notes

### 4.1 Automated Verification Commands
* **Resource & Valgrind Validation (Step 3):** `bash tests/test_dir_resources.sh` — **18/18 PASS** (`0` errors, `0 bytes in 0 blocks` leaked, `3 open (3 std)` FDs at exit).
* **Mandatory Scenarios 6 & 7 (Step 4):** `bash tests/test_student2_required.sh` — **4/4 PASS** (`myls -F` classification/sorting, `mydu` vs. `mydu -n`, symlink loop & `chmod 000` recovery, 40-level traversal under `ulimit -n 16`).
* **Experiments E2 & E3:** `bash experiments/e2_e3/run_e2_e3.sh && python3 experiments/e2_e3/plot_e2_e3.py`.

### 4.2 Live Demo Walkthrough (2–3 Minutes)
1. **Classification (`myls -F`):** Show a directory containing a regular file, subdirectory (`/`), symbolic link (`@`), and executable (`*`), and explain why `lstat()` is essential.
2. **Hard Links & H3 (`mydu` vs. `mydu -n`):** Run both commands on a tree with hard links to show exact logical size vs. double-counting inflation.
3. **Resilience & Bounded `DIR*`:** Demonstrate symlink loop safety, graceful continuation past a `chmod 000` directory, and a 40-level tree scanned under `ulimit -n 16` without `EMFILE`.
4. **E2–E3 Experimental Highlights:** Summarize linear file-count scaling (`44.04 ms` for `40,000` files), VFS depth overhead (`77.74 ms`, `95.3%` system time at depth `200`), and exact `+100% / +300% / +500%` inflation confirmation for H3.