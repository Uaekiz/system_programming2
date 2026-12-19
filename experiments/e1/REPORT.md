# Experiment E1 Report: Redirection Operator Ordering and Stream Routing (RQ1, H4)

**Responsible Module:** Student 1 — Umut Arda Ekiz (`include/shell.h`, `include/redirection.h`, `src/main.c`, `src/shell.c`, `src/redirection.c`)  
**Research Question and Hypothesis:** RQ1, H4

---

## 1. Experimental Environment and Measurement Methodology

All E1 measurements were executed in a single controlled environment (full metadata in `environment.txt`; strict build output in `build.txt`):

| Parameter | Value |
| :--- | :--- |
| **Date (UTC)** | `2026-12-19 13:22:54 UTC` |
| **Measured Commit** | `538025736d980474757b04349fd94af8898020a3` |
| **Operating System / Kernel** | `Ubuntu 24.04.5 LTS`, `Linux 6.18.58.1-microsoft-standard-WSL2 x86_64 GNU/Linux` |
| **Processor (CPU)** | `AMD Ryzen 5 6600H with Radeon Graphics` |
| **Compiler and Flags** | `gcc 14.3.0`, `-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude` (0 errors, 0 warnings) |
| **File System** | `ext4` (`/dev/sdd`, isolated `mktemp -d` directory under `/tmp`) |
| **Probe Program** | Deterministic C probe using raw POSIX `write()` (no stdio buffering): FD 1 (`STDOUT_MSG\n`, 11 B), FD 2 (`STDERR_MSG\n`, 11 B), FD 3 (`FD3_MSG\n`, 8 B), FD 9 (`FD9_MSG\n`, 8 B) |
| **Capture and Validation** | Python `subprocess.run()` capturing parent `stdout`/`stderr` pipes and target files separately; byte-for-byte cross-check against POSIX `/bin/sh` |
| **Repetitions** | `3` independent runs per scenario (`9` scenarios × `3` runs = `27` verified trials) |
| **Reproducibility** | `bash experiments/e1/run_e1.sh && python3 experiments/e1/plot_e1.py` |

Using raw `write()` calls in the probe eliminates C `stdio` line/block-buffering differences between terminals and files, ensuring that observed byte order and routing reflect solely kernel file-descriptor table transitions performed by `open()` and `dup2()`.

---

## 2. Experimental Design

* **Research Question (RQ1):** How does the order in which redirection operators are applied affect the targets of standard output (`FD 1`) and standard error (`FD 2`)?
* **Hypothesis (H4):** The outputs of `command > file 2>&1` and `command 2>&1 > file` are directed to different targets; the result depends on redirections being applied strictly from left to right.
* **Independent Variable:** Redirection operator combination and left-to-right ordering (`9` controlled scenarios covering baseline, `> out 2>&1`, `2>&1 > out`, `> out 2> err`, `2> err > out`, `2> err 1>&2`, `1>&2 2> err`, `>> out 2>&1`, and `3> fd3 9> fd9`).
* **Controlled Variables:** Identical binary (`minishell`), identical deterministic probe payload (`11 B` on `FD 1`, `11 B` on `FD 2`; plus `8 B` each on `FD 3`/`FD 9` for `E1-09`), fresh isolated working directory per run, identical kernel/filesystem.
* **Measured Outcomes:** Destination of `STDOUT_MSG` and `STDERR_MSG`, exact byte counts routed to terminal `stdout`, terminal `stderr`, and target files, exact file/stream contents, and byte-for-byte match against reference POSIX `/bin/sh`.

---

## 3. Experimental Results (Table E1-1)

All `27` individual run records are archived in `e1_raw.csv`, and aggregated scenario results are archived in `e1_results.csv`. Every scenario produced deterministic, identical outputs across all 3 repetitions and matched POSIX `/bin/sh` (`27/27 YES`).

| Scenario | Operator Order | `stdout` Target | `stderr` Target | Term `stdout` (B) | Term `stderr` (B) | Primary File Content | Secondary File Content | POSIX `/bin/sh` Match |
| :--- | :--- | :--- | :--- | :---: | :---: | :--- | :--- | :---: |
| `E1-01` | Baseline (no redir) | `terminal_stdout` | `terminal_stderr` | 11 | 11 | `out.txt`: `(empty)` | `err.txt`: `(empty)` | YES (3/3) |
| `E1-02` | `> out 2>&1` | `out.txt` | `out.txt` | 0 | 0 | `out.txt` (22 B): `STDOUT_MSG\nSTDERR_MSG\n` | `err.txt`: `(empty)` | YES (3/3) |
| `E1-03` | `2>&1 > out` | `out.txt` | `terminal_stdout` | 11 | 0 | `out.txt` (11 B): `STDOUT_MSG\n` | `err.txt`: `(empty)` | YES (3/3) |
| `E1-04` | `> out 2> err` | `out.txt` | `err.txt` | 0 | 0 | `out.txt` (11 B): `STDOUT_MSG\n` | `err.txt` (11 B): `STDERR_MSG\n` | YES (3/3) |
| `E1-05` | `2> err > out` | `out.txt` | `err.txt` | 0 | 0 | `out.txt` (11 B): `STDOUT_MSG\n` | `err.txt` (11 B): `STDERR_MSG\n` | YES (3/3) |
| `E1-06` | `2> err 1>&2` | `err.txt` | `err.txt` | 0 | 0 | `out.txt`: `(empty)` | `err.txt` (22 B): `STDOUT_MSG\nSTDERR_MSG\n` | YES (3/3) |
| `E1-07` | `1>&2 2> err` | `terminal_stderr` | `err.txt` | 0 | 11 | `out.txt`: `(empty)` | `err.txt` (11 B): `STDERR_MSG\n` | YES (3/3) |
| `E1-08` | `>> out 2>&1` (seeded) | `out.txt` | `out.txt` | 0 | 0 | `out.txt` (32 B): `SEED_LINE\nSTDOUT_MSG\nSTDERR_MSG\n` | `err.txt`: `(empty)` | YES (3/3) |
| `E1-09` | `3> fd3 9> fd9` | `terminal_stdout` | `terminal_stderr` | 11 | 11 | `fd3.txt` (8 B): `FD3_MSG\n` | `fd9.txt` (8 B): `FD9_MSG\n` | YES (3/3) |

![Experiment E1 Output Routing Chart](e1_redirection_routing.png)  
*Figure E1-1: Bytes routed to terminal `stdout`, terminal `stderr`, `out.txt`, and `err.txt` across scenarios `E1-01` through `E1-07` (`11 B` emitted on `FD 1` and `11 B` on `FD 2`; highlighted region contrasts the H4 pair `E1-02` vs. `E1-03`).*

---

## 4. Technical Analysis and Evaluation of Hypothesis H4

### 4.1 Step-by-Step File Descriptor Table Transitions (`E1-02` vs. `E1-03`)

In POSIX, `dup2(oldfd, newfd)` duplicates the **open file description pointer currently stored in slot `oldfd`** into slot `newfd`; it does **not** create a symbolic alias that dynamically tracks future rebindings of `oldfd`.

* **`E1-02` (`> out.txt 2>&1`):**
  1. `open("out.txt", O_WRONLY | O_CREAT | O_TRUNC, 0666)` followed by `dup2(fd, 1)` and `close(fd)` points `FD 1` to the open file description of `out.txt`.
  2. `dup2(1, 2)` copies `FD 1`'s current reference (`out.txt`) into `FD 2`.
  3. **Outcome:** Both `FD 1` and `FD 2` share the same open file description (and shared file offset) for `out.txt`, writing all `22 B` sequentially to `out.txt` and `0 B` to the terminal.
* **`E1-03` (`2>&1 > out.txt`):**
  1. `dup2(1, 2)` runs first, while `FD 1` still points to the inherited terminal `stdout` pipe. Thus `FD 2` receives a copy of the inherited `stdout` target.
  2. `open("out.txt", ...)` followed by `dup2(fd, 1)` and `close(fd)` rebinds `FD 1` to `out.txt`, leaving `FD 2` untouched.
  3. **Outcome:** `STDOUT_MSG\n` (`11 B`) is written to `out.txt`, while `STDERR_MSG\n` (`11 B`) arrives on the parent's `stdout` stream (`terminal_stdout`), with `0 B` on `terminal_stderr`.

### 4.2 Symmetric Proof (`E1-06` vs. `E1-07`) and Commutativity (`E1-04` vs. `E1-05`)

* **`E1-06` (`2> err 1>&2`) vs. `E1-07` (`1>&2 2> err`):** Demonstrates the exact dual behavior when `FD 1` duplicates `FD 2`. In `E1-06`, both streams reach `err.txt` (`22 B`); reversing the order in `E1-07` sends `STDOUT_MSG\n` (`11 B`) to `terminal_stderr` and `STDERR_MSG\n` (`11 B`) to `err.txt`.
* **`E1-04` (`> out 2> err`) vs. `E1-05` (`2> err > out`):** When operators target **disjoint descriptors** without `N>&M` duplication, order does not alter the final routing table (`11 B` in `out.txt`, `11 B` in `err.txt` in both orders). This clarifies RQ1 precisely: ordering alters targets specifically when a duplication operator (`>&`) reads a descriptor modified by an adjacent operator.
* **Append and Shared Offset (`E1-08`):** Seeding `out.txt` with `SEED_LINE\n` (`10 B`) and executing `>> out.txt 2>&1` yields `32 B` (`SEED_LINE\nSTDOUT_MSG\nSTDERR_MSG\n`), confirming that `O_APPEND` preserves prior content and that duplicated descriptors share a single file offset without overwriting each other.
* **Arbitrary Descriptor Redirection (`E1-09`):** `3> fd3.txt 9> fd9.txt` routes `FD 3` (`8 B`) and `FD 9` (`8 B`) to their respective files while keeping `FD 1` and `FD 2` intact (`11 B` each on terminal).

### 4.3 Verdict on Hypothesis H4

* **Verdict:** **Hypothesis H4 is fully supported by the experimental results.**
* Reversing `> out.txt 2>&1` (`E1-02`) to `2>&1 > out.txt` (`E1-03`) changed the target of `stderr` from `out.txt` (`22 B` combined) to `terminal_stdout` (`11 B` terminal + `11 B` file), confirmed identically across all repetitions and verified byte-for-byte against POSIX `/bin/sh` (`27/27`).

---

## 5. Limitations

* The harness tests deterministic single-process output using unbuffered `write()` calls; real-world programs using C `stdio` (`stdout` block-buffered when redirected to a file vs. `stderr` unbuffered) may interleave lines differently inside a shared file (`> out 2>&1`) unless streams are flushed.
* Interactive terminal TTY detection (`isatty()`) is not exercised inside piped `subprocess.run()` captures; interactive prompt behavior and shell FD preservation across commands are verified separately in `tests/test_student1_required.sh` and `tests/test_shell_resources.sh`.

*Integration note: This document is Student 1's E1 report contribution. Renumber Table E1-1 and Figure E1-1 when consolidating E1–E4 into `doc/Project_Report.pdf`.*
