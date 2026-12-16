# Experiments E2 and E3 Report: Directory Traversal Behavior (RQ2) and Inode/Hard-Link Effect (RQ3, H3)

**Responsible Module:** Student 2 — Directory Listing and Inode Analysis (`include/dir_manager.h`, `src/dir_manager.c`)  
**Research Questions and Hypothesis:** RQ2, RQ3, H3

---

## 1. Experimental Environment and Measurement Methodology

All measurements were executed on a single hardware, operating system, and file system configuration (full details in `environment.txt`; build output in `build.txt`):

| Parameter | Value |
| :--- | :--- |
| **Date (UTC)** | `2026-12-16 22:24:07 UTC` |
| **Operating System / Kernel** | `Linux 6.6.87.2-microsoft-standard-WSL2 x86_64 GNU/Linux` |
| **Processor (CPU)** | `12th Gen Intel(R) Core(TM) i5-1235U` |
| **Compiler and Flags** | `gcc 13.3.0`, `-std=c11 -Wall -Wextra -Wpedantic -Werror -O2 -Iinclude` (0 errors, 0 warnings) |
| **File System** | `ext4` (`/dev/sdd`, isolated temporary directory under `/tmp`) |
| **Timing Method** | External Python harness (`run_e2_e3.sh`): `time.perf_counter()` for wall-clock (`real`) time and POSIX `os.wait4()` `rusage` for `user` and `system` CPU times over `./minishell` (via stdin pipe) |
| **Cache and Repeat Policy** | Warm-cache (1 untimed warm-up pass followed by **5 measured runs** per E2 configuration) |
| **Reproducibility** | `bash experiments/e2_e3/run_e2_e3.sh && python3 experiments/e2_e3/plot_e2_e3.py` |

Measured `real`, `user`, and `system` times include launching `./minishell`, parsing and executing the `mydu` built-in command, writing and flushing the redirected summary output to file, and cleanly exiting the shell process.

---

## 2. Experiment E2: Effect of File Count and Directory Depth on Traversal Behavior (RQ2)

### 2.1 Experimental Design

* **Research Question (RQ2):** How does traversal behavior change as the number of files and the depth of the directory tree increase?
* **Independent Variables:** Total number of regular files (`500`–`40,000`), directory tree depth (`1`–`500`), branching topology (shallow, balanced, deep), and presence of unreadable directories (`chmod 000`).
* **Controlled Variables:** Identical hardware and `ext4` file system, `128 B` payload per regular file, warm-cache state, inode tracking enabled (`mydu`), `5` repeated runs per configuration.
* **Measured Outcomes:** `real` time (mean and standard deviation), `user` and `system` CPU times, counted regular files and directories, and reported error count.

### 2.2 Numerical Results (Table 1)

All 40 individual run records are stored in `e2_raw.csv`, and aggregated statistics are stored in `e2_summary.csv`.

| Scenario | Depth | Files Counted | Directories Counted | Errors | Real Mean (ms) | Real Std Dev (ms) | User Mean (ms) | System Mean (ms) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `e2_shallow_1000` | 1 | 1,000 | 1 | 0 | 1.464 | 0.140 | 0.787 | 0.565 |
| `e2_shallow_5000` | 1 | 5,000 | 1 | 0 | 5.868 | 0.579 | 1.217 | 3.915 |
| `e2_shallow_20000` | 1 | 20,000 | 1 | 0 | 22.819 | 1.617 | 2.453 | 19.950 |
| `e2_shallow_40000` | 1 | 40,000 | 1 | 0 | 44.035 | 0.802 | 3.165 | 40.162 |
| `e2_balanced_d4_20000` | 4 | 20,000 | 1,111 | 0 | 25.717 | 0.737 | 3.044 | 21.157 |
| `e2_deep_500_low` | 500 | 500 | 501 | 0 | 15.257 | 6.928 | 0.000 | 11.507 |
| `e2_deep_200_20000` | 200 | 20,000 | 201 | 0 | 77.738 | 1.005 | 4.979 | 74.060 |
| `e2_errors_5000` | 2 | 5,000 | 11 | 10 | 8.322 | 7.960 | 2.145 | 2.589 |

![Experiment E2 Traversal Time Chart](e2_traversal_time.png)  
*Figure 1: Mean `mydu` traversal time across file counts and directory depths (5-run average, in ms; error bars represent ±1 standard deviation).*

### 2.3 Technical Interpretation of E2 Findings

1. **Linear Scaling with File Count (Constant Depth = 1):**  
   Increasing the file count 40-fold (`1,000 → 5,000 → 20,000 → 40,000`) scales mean wall-clock time nearly linearly (`1.464 ms → 5.868 ms → 22.819 ms → 44.035 ms`, approximately `1.10 µs` per file at `40,000` files). This confirms that the dynamically resizing `(st_dev, st_ino)` hash set maintains $O(1)$ amortized lookup/insertion cost without introducing an $O(N^2)$ bottleneck.
2. **System-Call-Dominated Workload (`System` > `User`):**  
   In `e2_shallow_40000`, `91.2%` of total execution time (`40.162 ms / 44.035 ms`) is spent in kernel mode (`system`), rising to `95.3%` (`74.060 ms / 77.738 ms`) in `e2_deep_200_20000`. Traversal cost is therefore governed primarily by per-entry `lstat()` and `readdir()` (`getdents64`) system calls rather than user-space memory management or hashing.
3. **Impact of Tree Depth on VFS Path Resolution (Constant 20,000 Files):**  
   At a fixed `20,000` files, `e2_balanced_d4_20000` (`1,111` directories, depth `4`) completes in `25.717 ms`, only `12.7%` slower than `e2_shallow_20000` (`22.819 ms`). In contrast, `e2_deep_200_20000` (`201` directories, depth `200`) takes `77.738 ms` — **3.41×** slower than the shallow tree and **3.02×** slower than the balanced tree despite having fewer directories. Similarly, `e2_deep_500_low` (`500` files, `15.257 ms`) is **10.4×** slower than `e2_shallow_1000` (`1,000` files, `1.464 ms`).  
   **Technical Cause:** Consistent with the course POSIX scope, the implementation constructs full path strings and invokes `lstat(full_path, &st)` for every entry. In deep trees, the Linux VFS must resolve $O(\text{depth})$ path components (`dentry` lookups) on every `lstat()` call, yielding $O(\text{files} \times \text{depth})$ kernel path-walk overhead.
4. **Bounded Open `DIR*` Streams and Error Resilience:**  
   * `e2_deep_500_low` traverses `501` nested directories with `0` errors. Pushing subdirectory paths onto `path_stack_t` and calling `closedir()` before descending guarantees at most **1 open `DIR*`** stream at any moment.
   * `e2_errors_5000` encounters `10` unreadable (`chmod 000`) directories, accurately reports `Errors: 10` to `stderr`, and continues scanning the remaining `11` accessible directories to count all `5,000` regular files without aborting.
5. **Measurement Variance:**  
   The higher standard deviations in `e2_deep_500_low` (`6.928 ms`) and `e2_errors_5000` (`7.960 ms`) stem from short-lived process scheduling jitter under WSL2 and, for `e2_errors_5000`, repeated error formatting to `stderr`. The `0.000 ms` `user` time recorded for `e2_deep_500_low` reflects user-space CPU consumption falling below kernel `rusage` tick granularity.

---

## 3. Experiment E3: Hard-Link Double Counting and Inode Tracking Effect (RQ3, H3)

### 3.1 Experimental Design

* **Research Question (RQ3):** What deviation arises in the computed total file size when hard links are not tracked?
* **Hypothesis (H3):** The total logical file size computed without hard-link tracking may be inflated by double counting when the same file has more than one directory entry.
* **Independent Variables:** Inode tracking mode (`mydu`: enabled vs. `mydu -n`: disabled) and number of additional hard links per unique regular file (`0`, `1`, `3`, `5`).
* **Measured Outcomes:** Computed logical size (bytes and MiB), expected true logical size, skipped hard-link count, and inflation deviation in bytes and percentage (`e3_summary.csv`).

### 3.2 Numerical Results (Table 2)

| Scenario | Unique Files | Added Hard Links | Expected True Size (B) | `mydu` Inode ON (B) | `mydu -n` Inode OFF (B) | Skipped Hard Links | Deviation (B) | Deviation (%) | `mydu` Exact Match |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `e3_c0_no_hl` | 100 (× 4 KiB) | 0 | 409,600 | 409,600 | 409,600 | 0 | 0 | 0.00% | YES |
| `e3_c1_hl_1x` | 100 (× 4 KiB) | 100 (+1/file) | 409,600 | 409,600 | 819,200 | 100 | +409,600 | +100.00% | YES |
| `e3_c2_hl_3x` | 100 (× 4 KiB) | 300 (+3/file) | 409,600 | 409,600 | 1,638,400 | 300 | +1,228,800 | +300.00% | YES |
| `e3_c3_hl_5x_64k` | 50 (× 64 KiB) | 250 (+5/file) | 3,276,800 | 3,276,800 | 19,660,800 | 250 | +16,384,000 | +500.00% | YES |

![Experiment E3 Inode Deviation Chart](e3_inode_deviation.png)  
*Figure 2: Comparison of expected true logical size against `mydu` (inode tracking enabled) and `mydu -n` (inode tracking disabled) across hard-link configurations, in MiB.*

### 3.3 Evaluation of Hypothesis H3

* **Verdict:** **Hypothesis H3 is fully supported by the experimental results.**
* In the control tree without hard links (`e3_c0_no_hl`), both `mydu` and `mydu -n` match the expected `409,600 B` (`0.39 MiB`) exactly (`0.00%` deviation).
* When $k$ additional hard links are created per file, disabling inode tracking (`mydu -n`) treats each directory entry referencing the same `(st_dev, st_ino)` pair as an independent file, inflating the reported total by exactly $+k \times 100\%$ (`+100%`, `+300%`, and `+500%`; e.g., reporting `18.75 MiB` instead of the true `3.125 MiB` in `e3_c3_hl_5x_64k`).
* With `(st_dev, st_ino)` tracking enabled, default `mydu` detects and skips every duplicate hard link (`100`, `300`, and `250`) and reproduces the exact expected logical byte count (`on_exact_match = YES`) across all four scenarios.

---

## 4. Limitations and Future Work

* **Measurement Environment:** E2 timings were collected under WSL2 on an `ext4` volume in warm-cache conditions; cold-cache runs, rotational disks, or network file systems (e.g., NFS) would exhibit higher absolute latencies and greater I/O wait variance.
* **Path Resolution Optimization:** The $O(\text{files} \times \text{depth})$ kernel overhead observed on deeply nested trees can be reduced beyond the core course API scope by using directory-relative calls (`openat()` / `fstatat()`).
* **Logical vs. Physical Disk Usage:** Per specification, `mydu` sums logical sizes (`st_size`) rather than allocated physical blocks (`st_blocks * 512`), which may differ for sparse files or block-aligned allocations.