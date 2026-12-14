# File Operations and I/O Benchmark — Technical Design

**Responsible student:** Yusuf Büyüktaş (Student 3)

**Implementation reference:** [PR #3](https://github.com/Uaekiz/system_programming2/pull/3), commit [`0f3c2f9`](https://github.com/Uaekiz/system_programming2/tree/0f3c2f9599f9ca8c321d6262fc9251c96e4f54ba).

## 1. Architecture and interfaces

The file operations module implements seven built-in commands behind the declarations in `include/file_ops.h`. The mini-shell parses the command line into `argc` and `argv` and dispatches the corresponding `cmd_*` handler in `src/file_ops.c`. Handlers return zero on success and nonzero on failure. The file creation mask is process state: executing `myumask` in the shell process allows later commands in that session to observe the new mask.

```text
Command line -> shell parser -> built-in dispatch
                               -> cmd_* (file_ops.c)
                                  -> POSIX calls / C stdio
                                  -> status, output or diagnostic
```

The module's implementation is reviewed separately from the experimental artifacts. On a documentation-only branch, the implementation may not yet be present; use the referenced implementation commit for reproduction.

## 2. File and link commands

| Command | Interface | Behaviour |
| --- | --- | --- |
| `mylink source target` | `link()` | Adds a directory entry for an existing inode. |
| `mysymlink target link_name` | `symlink()` | Creates a symbolic link storing a pathname, which may be dangling. |
| `myreadlink link_name` | `readlink()` | Prints the stored pathname without following the link. |
| `mychmod mode file` | `chmod()` | Changes permission and supported special mode bits using an octal argument. |
| `myumask [mask]` | `umask()` | Displays the current creation mask or sets a new octal mask. |
| `myunlink file` | `unlink()` | Removes a directory entry, not necessarily the underlying file immediately. |

Hard links share an inode and its metadata on the same filesystem. Symbolic links are separate filesystem objects containing a target pathname. A relative symbolic-link target is resolved relative to the directory containing that link when it is followed. Removing one hard link does not invalidate another hard link to the same file.

The octal parser rejects empty arguments, non-octal digits and values outside the permitted range. `mychmod` accepts values through `07777`; `myumask` accepts values through `0777`. A creation mask removes permission bits from the mode requested when a file is created; it does not modify existing files. In the ordinary case without inherited default ACLs, a requested file mode of `0666` and mask `0027` produce mode `0640`.

### Dynamic symbolic-link reading

`readlink()` does not append a null terminator. The implementation allocates an initial capacity of 256 bytes plus space for a terminator. If the returned length equals the capacity, it frees the buffer, doubles the capacity and retries. A capacity guard prevents unsafe growth. When the complete target fits, the handler appends a null byte, prints the target and frees the allocation. Error paths also release the allocation.

## 3. Open file lifetime after unlink

`tests/test_unlink_open.c` is a standalone demonstration of the distinction between a pathname and an open descriptor. It creates a new file with `O_CREAT | O_EXCL | O_RDWR`, writes a known payload, checks `st_nlink == 1`, unlinks the name, and confirms `lstat()` fails with `ENOENT`. The still-open descriptor reports `st_nlink == 0` through `fstat()`. The test rewinds with `lseek()`, reads and compares the payload, and closes the descriptor. It cleans up the pathname if an error occurs before unlinking.

The observed evidence is continued data access after the directory entry disappears, followed by successful close. POSIX file lifetime explains why the object can be reclaimed after its last link and open reference disappear; the test does not directly measure physical block reclamation.

## 4. I/O benchmark design

`mycat_bench source target_prefix` executes all ten configurations, generating a separate suffixed target for each and verifying its size/content internally. The single-configuration form `mycat_bench source target METHOD [BUFFER]` runs only the selected copy and leaves verification to the external experiment harness.

| Method | Command method | Application transfer size | Implementation |
| --- | --- | --- | --- |
| A | `sys-byte` | 1 B | `read()` / `write()` |
| B | `sys-buffer` | 128, 1024, 8192, 65536 B | Block `read()` / `write()` |
| C | `stdio-char` | 1 character | `fgetc()` / `fputc()` |
| D | `stdio-buffer` | 128, 1024, 8192, 65536 B | `fread()` / `fwrite()` |

A and B share the system-call copy loop. Positive short reads are copied using their actual length; `write_all()` loops until all bytes have been written or an error occurs. Zero-length writes are rejected to avoid an infinite loop. Method C stores the result of `fgetc()` in an `int` to distinguish all byte values from `EOF`. Method D uses the actual number of bytes returned by `fread()` and checks that `fwrite()` writes that number. Both stdio methods check input errors and flush/check output before closing. The libc internal buffering remains enabled; application transfer size is not the same as the internal libc buffer size.

### Destination safety and resource ownership

The implementation opens and validates source and target descriptors before truncating the destination. It rejects nonregular files, identical source/target device and inode pairs, targets with multiple hard links, and symbolic-link destinations (`O_NOFOLLOW`). `O_NONBLOCK` avoids waiting on FIFO opens before file-type checks. Once the checks succeed, `ftruncate()` clears the destination. This reduces accidental overwrite hazards but does not implement atomic replacement: an existing accepted destination can contain partial output if a later write fails.

On successful `fdopen()`, ownership transfers from the raw descriptor to its `FILE *` stream. The raw descriptor variable is invalidated, preventing a double close. A shared cleanup path closes whichever resources remain owned by the function and reports close failures. Temporary verification streams and dynamically allocated output names are also released. Usage errors and failed calls are reported through stderr and nonzero return statuses.

## 5. Validation evidence

The following results were recorded during individual development of the referenced implementation, before final team integration.

| Validation | Recorded result |
| --- | --- |
| Full build with `-Wall -Wextra -Wpedantic -Werror` | Passed |
| `tests/test_file_ops_stage5.sh` | 62/62 functional, boundary and integration checks |
| `tests/test_file_ops_stage6.sh` (Valgrind) | 20/20 checks; no reported leaks or errors, only standard descriptors at exit in tested cases |
| `tests/test_file_ops_stage6.sh` (Strace) | 4/4 configurations; verified output |
| E4 performance experiment | 30/30 verified copies, 10 configurations × 3 repetitions |

The boundary suite covers empty and small binary sources, buffer boundaries, paths containing spaces, long/dangling symbolic links, permission errors, invalid arguments, unsafe destinations and interactions with directory commands and redirection. The resource suite checks both success and selected failure paths. These tests are not a proof of correctness for all possible inputs or concurrent filesystem changes.

## 6. Experimental evidence and limitations

See [E4 experiment artifacts](../../experiments/e4/README.md) for the source size, measured times, environment, graph, verification records and reproducibility instructions. The benchmark command supports smaller files for functional tests; the E4 harness uses the required 20 MiB source. The measurements include process startup and stdio flushing but no `fsync()`. They characterize warm-cache copying under the recorded WSL2 environment, not durable storage throughput. The implementation reports interrupted system calls as errors rather than retrying `EINTR`, which the assignment does not require. It does not preserve source metadata, provide atomic destination replacement, or guarantee safe operation under adversarial concurrent filesystem changes.

Final integration, the shared README, `tests/test_suite.sh`, and the combined report remain team responsibilities. This document is a module-level reference, not the final project report.
