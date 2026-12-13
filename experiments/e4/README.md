# E4 — I/O Buffering Performance Experiment

**Responsible student:** Yusuf Büyüktaş (Student 3)
**Experiment date:** 13 December 2026
**Measured implementation:** `0f3c2f9599f9ca8c321d6262fc9251c96e4f54ba` (`feat/file-ops-benchmark`, [PR #3](https://github.com/Uaekiz/system_programming2/pull/3))

## Objective

E4 investigates RQ4: the performance difference between system-call-based and standard-C-library-based copying. H1 predicts that byte-level system calls are slower than buffered system calls. H2 predicts initial improvement with larger system-call buffers, but not a constant rate of improvement under all conditions.

## Evidence files

| File | Purpose |
| --- | --- |
| `run_e4_benchmark.py` | Original external measurement and verification harness |
| `raw.csv` | All 30 individual measurements, including correctness and hashes |
| `summary.csv` | Three runs, mean and sample standard deviation per metric and configuration |
| `environment.txt` | Recorded hardware, OS, compiler flags, source hash, revision and methodology |
| `mean_real_time.svg` | Mean elapsed time in seconds on a logarithmic axis |
| `build.txt` | Build log from the measured implementation |

## Reproduction

Use Linux or WSL as a normal user. Requirements: Python 3.9+ (standard library only), GCC, GNU Make, Git and standard Linux utilities (`lscpu`, `free`, `df`). The repository and the home directory must be on the same filesystem. Start with a clean tracked working tree. The measured C implementation must be present; this evidence branch may be reviewed before PR #3 is merged.

From the repository root, once the implementation and evidence are both available:

```bash
python3 experiments/e4/run_e4_benchmark.py
```

To reproduce the exact measured revision without changing the current working tree, create a separate Git worktree from a checkout that contains this evidence directory:

```bash
HARNESS="$PWD/experiments/e4/run_e4_benchmark.py"
git worktree add --detach ../system_programming2-e4 0f3c2f9599f9ca8c321d6262fc9251c96e4f54ba
(cd ../system_programming2-e4 && python3 "$HARNESS")
```

The measured commit must be available locally (fetch the feature branch if necessary). The script runs `make clean` and rebuilds with the flags recorded in `environment.txt`. It writes a new results directory under `~/e4-results/`; it does not overwrite the archived results in this directory. Generated source and target files are temporary and are not committed.

## Method

- Ubuntu 24.04.5 LTS under WSL2, kernel 5.15.167.4, ext4; Intel Core i5-12500H, four logical CPUs visible to WSL, 8.7 GiB guest RAM; GCC 13.3.0.
- One deterministic 20 MiB binary source (20,971,520 bytes), seed 30704; ten configurations, three runs each, shuffled within each round using the recorded seed.
- A: 1-byte `read`/`write`; B: buffered `read`/`write`; C: `fgetc`/`fputc`; D: `fread`/`fwrite`. B and D use 128, 1024, 8192 and 65536-byte application-level buffers.
- Command: `./minishell -c "mycat_bench source.bin TARGET METHOD [BUFFER]"` (the harness uses the absolute executable path).
- External elapsed time: `time.perf_counter_ns()` around the subprocess; child user/system CPU time: differences in `resource.getrusage(resource.RUSAGE_CHILDREN)`.
- Timing includes startup, parsing, open, copy, stdio flushing, close and exit. It excludes source generation, cache warming and output validation.
- Each run creates a new target. Size, byte-for-byte content, exit status and SHA-256 are checked outside timing.

## Findings

All 30 recorded measurements passed validation. The 1-byte system-call method took 23.121847 s on average; character-level stdio took 0.233345 s (approximately 99.09 times faster). The lowest observed mean was 0.015740 s for buffered system calls at 8 KiB, compared with 0.015967 s at 64 KiB. H1 and H2 are supported under these conditions. The small difference between 8 and 64 KiB is not sufficient to establish a universally optimal buffer size. See `summary.csv` for all measurements and variability.

![E4 mean elapsed copy time (seconds, logarithmic scale)](mean_real_time.svg)

## Limitations

This is a warm-source-cache experiment, not a durable physical-media throughput test: no `fsync()` or global cache drops were used. Libc's internal buffering remains enabled. Only three repetitions were performed per configuration; scheduling, virtualization, cache state and CPU accounting resolution may influence short measurements. Zero recorded user time does not imply that no user-space work occurred. Repeated experiments on different systems need not reproduce the same timing values.
