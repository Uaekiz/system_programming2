# Mini-Shell Core and Redirection Module Documentation (`shell` & `redirection`)

**Owner:** Student 1 — Umut Arda Ekiz  
**Source Files:** `include/shell.h`, `include/redirection.h`, `src/main.c`, `src/shell.c`, `src/redirection.c`  
**Associated Tests and Experiments:** `tests/test_shell_resources.sh`, `tests/test_student1_required.sh`, `experiments/e1/`

---

## 1. Module Overview and Interface Contract

The mini-shell and redirection subsystem acts as the entry point and command dispatcher for `minishell`, coordinating external POSIX commands with the built-in modules implemented by Student 2 (`dir_manager`) and Student 3 (`file_ops`).

```c
/* include/redirection.h */
int  apply_redirections(const redirection_t *redirs, int count);
void free_redirections(redirection_t *redirs, int count);

/* include/shell.h */
int  run_shell_loop(void);
int  parse_command_line(const char *line, command_t *cmd);
int  execute_command(const command_t *cmd);
void free_command(command_t *cmd);
```

* `main.c` supports both interactive/scripted loop mode (`./minishell`) and single-command execution (`./minishell -c "command"`) for reproducible automated testing and experiments.
* `parse_command_line()` returns `1` on a valid command, `0` on empty/whitespace-only input (ignored silently), and `-1` on syntax or memory errors (diagnostic printed to `stderr`; shell continues running).

---

## 2. Key Design Decisions

### 2.1 Quote-Aware Lexer and Ordered Redirection Parser (`shell.c`)
* Command lines are scanned into a typed `token_list_t` (`TOK_WORD`, `TOK_REDIR_IN`, `TOK_REDIR_OUT`, `TOK_REDIR_APPEND`, `TOK_REDIR_DUP`) before building `command_t`.
* Single quotes (`'...'`), double quotes (`"..."` with `\"` and `\\` escapes), and backslash escapes preserve whitespace and redirection characters as literal argument text (e.g., `echo 'a > b'` passes `a > b` as a single argument rather than redirecting).
* Unquoted digits immediately preceding `<` or `>` (such as `2>`, `2>&1`, `3>`, `9>`) are parsed and range-validated (`0`–`1024`) as explicit source file descriptors.
* Redirection tokens are stored in a dynamically resized array (`cmd->redirs`) in **exact left-to-right appearance order**, separated cleanly from `cmd->argv`.
* Incomplete redirections (e.g., `echo hi >`, `2>&`), unclosed quotes, invalid descriptor numbers, or redirection-only lines without a command emit descriptive messages to `stderr`, free all partial allocations, and return cleanly to the prompt.

### 2.2 Process Model and Shell FD Isolation
* **External commands** follow the POSIX `fork()` → child `apply_redirections()` → `execvp()` → parent `waitpid()` model. Because `open()` and `dup2()` execute strictly inside the child process, the parent shell's standard descriptors (`0`, `1`, `2`) are never permanently modified.
* Exit status propagation preserves POSIX conventions: `127` for `ENOENT` (command not found), `126` for non-executable/permission errors, `WEXITSTATUS(status)` for normal exits, and `128 + WTERMSIG(status)` for signal termination.
* **Built-in commands** (`cd`, `exit`, `myumask`, `myls`, `mydu`, `mylink`, `mysymlink`, `myreadlink`, `mychmod`, `myunlink`, `mycat_bench`) execute in-process so stateful commands (`cd`, `myumask`) persist across subsequent commands. When redirections are attached to a built-in, `run_builtin_redirected()` saves every targeted descriptor using `fcntl(orig, F_DUPFD_CLOEXEC, 10)`, applies redirections left to right, flushes `stdout`/`stderr`, and restores all descriptors in reverse order (closing descriptors that were originally closed).

### 2.3 Left-to-Right `dup2()` and Temporary FD Hygiene (`redirection.c`)
* `apply_redirections()` iterates sequentially from index `0` to `count - 1`:
  * `<` (`REDIR_INPUT`): `open(filename, O_RDONLY)`
  * `>`, `2>`, `N>` (`REDIR_OUTPUT_TRUNC`): `open(filename, O_WRONLY | O_CREAT | O_TRUNC, 0666)`
  * `>>`, `N>>` (`REDIR_OUTPUT_APPEND`): `open(filename, O_WRONLY | O_CREAT | O_APPEND, 0666)`
  * `2>&1`, `N>&M` (`REDIR_DUP_FD`): `dup2(target_fd, src_fd)` (with `fcntl(target_fd, F_GETFD)` check when `src_fd == target_fd`).
* Passing mode `0666` to `open()` allows the active process `umask` (modified via `myumask`) to determine final file permissions accurately.
* After `dup2(fd, target_fd)`, the temporary descriptor `fd` is immediately closed—**guarded by `if (fd != target_fd)`** so that when `open()` naturally allocates the exact requested slot (e.g., `FD 3` for `3> fd3.txt`), the target descriptor is not accidentally closed.

### 2.4 Strict Memory and Descriptor Resource Management
* All dynamically allocated strings, token arrays, `argv` vectors, redirection filenames, and `getline()` line buffers are freed on every normal and error path.
* In `fork()` child failure paths (when `apply_redirections()` or `execvp()` fails), `cleanup_child_memory()` releases inherited `cmd` and `g_current_line` allocations before `_exit()`, ensuring `0 bytes in 0 blocks` even under Valgrind's `--errors-for-leak-kinds=all` mode.

---

## 3. Usage Examples (Contribution to `README.md`)

```text
# Interactive mode
./minishell
minishell> echo "hello world" > out.txt
minishell> echo 'second line' >> out.txt
minishell> cat < out.txt

# Redirection ordering (RQ1 / H4)
minishell> sh -c 'echo OUT; echo ERR >&2' > both.txt 2>&1
minishell> sh -c 'echo OUT; echo ERR >&2' 2>&1 > only_out.txt

# Custom file descriptors (N>)
minishell> sh -c 'echo FD3 >&3; echo FD9 >&9' 3> fd3.txt 9> fd9.txt

# Redirecting built-ins
minishell> myls -F src > src_list.txt
minishell> mydu . > du.txt 2> du.err
minishell> exit 0

# Single-command mode (used by automated tests and experiments)
./minishell -c "echo single-command > test.txt"
```

---

## 4. Verification and Live Demonstration Notes

### 4.1 Automated Verification Commands
* **Resource & Valgrind Validation (Step 3):** `bash tests/test_shell_resources.sh` — **18/18 PASS** (`0` errors, `0 bytes in 0 blocks` leaked, `3 open (3 std)` FDs at exit).
* **Mandatory Scenarios 1–5 (Step 4):** `bash tests/test_student1_required.sh` — **5/5 PASS** (external command + `waitpid`, `>` / `>>`, `<`, `> out 2>&1` vs. `2>&1 > out`, `3>` / `9>`, syntax recovery).
* **Experiment E1 (RQ1 & H4):** `bash experiments/e1/run_e1.sh && python3 experiments/e1/plot_e1.py` — **27/27 runs matched POSIX `/bin/sh`**.

### 4.2 Live Demo Walkthrough (2–3 Minutes)
1. **Interactive Loop & Quoting:** Enter an empty line (no error), run an external command with single/double quotes (`printf '%s|%s\n' "hello world" 'a > b'`), and show an intentional syntax error (`echo "unclosed`) followed by normal recovery.
2. **Basic Redirections (`>`, `>>`, `<`):** Demonstrate truncation vs. appending and reading back via `cat < out.txt`.
3. **H4 Ordering Contrast (`> out 2>&1` vs. `2>&1 > out`):** Run both orders on a command emitting to `stdout` and `stderr`, inspect terminal output and file contents, and explain the kernel FD table step by step (`dup2()` copies the *current* open file description).
4. **Custom FD (`3>` / `9>`) & Built-in Integration:** Show `3>`/`9>` routing and `myls -F > list.txt` while confirming the shell's own `stdout`/`stderr` remain unaffected afterward.
