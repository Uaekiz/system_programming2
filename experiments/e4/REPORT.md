# E4 — I/O Buffering Performance

Student 3: Yusuf Büyüktaş | Experiment date: 13 December 2026

## Experimental method

RQ4 asks how system-call-based copying differs in performance from standard C I/O. H1 predicts that one-byte `read()`/`write()` copying takes longer than buffered system calls. H2 predicts initial improvement with larger system-call buffers, but not a constant rate of improvement.

The experiment ran on Ubuntu 24.04.5 LTS (WSL2, kernel 5.15.167.4), ext4, Intel Core i5-12500H (four logical CPUs visible to WSL), 8.7 GiB guest RAM and GCC 13.3.0. The measured revision was `0f3c2f9599f9ca8c321d6262fc9251c96e4f54ba`, compiled with C11, POSIX.1-2008, `-Wall -Wextra -Wpedantic -Werror -g` and no explicit optimization flag. Method and transfer size were the independent variables; elapsed, user and system time and output correctness were the outcomes. Hardware, software, source data and source-warming policy were held constant.

A deterministic 20 MiB (20,971,520-byte) binary source (seed 30704) was copied three times per configuration, with a seeded shuffle within each of three rounds. Each run used a fresh target. The four methods were A: one-byte `read/write`; B: buffered `read/write`; C: `fgetc/fputc`; D: `fread/fwrite`. B and D used 128 B, 1 KiB, 8 KiB and 64 KiB application-level buffers; libc internal buffering remained enabled. The harness invoked `./minishell -c "mycat_bench source.bin TARGET METHOD [BUFFER]"` using the absolute executable path in a temporary working directory.

Elapsed time was measured externally using Python `time.perf_counter_ns()` around `subprocess.run()`; child CPU times used deltas from `resource.getrusage(resource.RUSAGE_CHILDREN)`. Timing included process startup, parsing, open, copying, stdio flushing, close and exit; it excluded data generation, cache warming and verification. All 30 outputs passed size, byte-for-byte and SHA-256 checks with exit status zero.

## Results

**Table E4-1. Individual elapsed times, mean elapsed/user/system times and sample elapsed-time standard deviation (seconds; n = 3 per configuration).**

| Method / buffer | Real 1 | Real 2 | Real 3 | Real mean | User mean | System mean | Real SD |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A / 1 B | 22.649797 | 22.916548 | 23.799198 | 23.121847 | 2.450673 | 20.678627 | 0.601574 |
| B / 128 B | 0.186477 | 0.194420 | 0.197028 | 0.192642 | 0.026960 | 0.165464 | 0.005496 |
| B / 1 KiB | 0.031839 | 0.032638 | 0.041960 | 0.035479 | 0.006944 | 0.028196 | 0.005627 |
| B / 8 KiB | 0.015904 | 0.015553 | 0.015764 | 0.015740 | 0.000000 | 0.014373 | 0.000177 |
| B / 64 KiB | 0.014356 | 0.016669 | 0.016877 | 0.015967 | 0.000000 | 0.015653 | 0.001399 |
| C / 1 B | 0.222059 | 0.225742 | 0.252233 | 0.233345 | 0.216235 | 0.016864 | 0.016461 |
| D / 128 B | 0.020807 | 0.028594 | 0.021891 | 0.023764 | 0.003130 | 0.020295 | 0.004218 |
| D / 1 KiB | 0.022425 | 0.022410 | 0.023009 | 0.022615 | 0.000000 | 0.022242 | 0.000342 |
| D / 8 KiB | 0.018007 | 0.021348 | 0.018062 | 0.019139 | 0.000000 | 0.016348 | 0.001913 |
| D / 64 KiB | 0.015989 | 0.015447 | 0.018788 | 0.016741 | 0.000000 | 0.016374 | 0.001793 |

![Mean elapsed time by transfer size with sample standard deviation error bars](buffer_performance.png)

**Figure E4-1.** Mean elapsed time (seconds, logarithmic vertical axis) versus application-level transfer size. Error bars show ±1 sample standard deviation, not confidence intervals. The horizontal axis uses equally spaced categories. The 1 B points represent methods A and C; the remaining points represent B and D. The original all-configuration chart and complete per-run CPU times remain in `mean_real_time.svg`, `raw.csv` and `summary.csv`.

## Discussion and conclusion

**RQ4:** Character-level stdio took 0.233345 s versus 23.121847 s for one-byte system calls (approximately 99.09× speedup). The difference is consistent with libc buffering reducing kernel transitions. At 128 B, buffered stdio was approximately 8.11× faster than buffered system calls; at 8 KiB and 64 KiB the system-call means were slightly lower. Thus no single I/O family was fastest at every transfer size.

**H1 — Supported.** All four buffered system-call configurations had lower mean elapsed times than the one-byte system-call approach. At 8 KiB, the observed speedup was approximately 1,469×. The one-byte method spent about 89.4% of its measured CPU time in system mode, consistent with substantial kernel-transition overhead.

**H2 — Supported.** The system-call mean fell by 81.58% from 128 B to 1 KiB and by 55.64% from 1 KiB to 8 KiB. Increasing to 64 KiB increased the mean by 1.44%. The 8 KiB configuration had the lowest mean (15.740 ms) and sample SD (0.177 ms) among buffered configurations. However, 64 KiB had a faster individual run (14.356 ms), and the difference in means is small relative to variability. The data do not establish a universally optimal buffer size.

**Limitations:** The source was read before every trial (warm-source-cache conditions). No `fsync()` or global cache drops were used; elapsed times therefore do not measure durable physical-media throughput. Libc buffering, WSL2 virtualization, scheduling, caching and CPU-accounting resolution may affect the short runs. Some recorded user times are zero because of CPU accounting granularity; this does not imply no user-space work. With only three repetitions, small differences are descriptive rather than evidence of statistical significance. Both hypotheses are supported under the tested conditions; additional repetitions, native Linux comparisons and durability-controlled experiments are possible future work.

Evidence and reproducibility instructions: [E4 README](README.md), [environment](environment.txt), [raw measurements](raw.csv), [summary](summary.csv), [measurement harness](run_e4_benchmark.py), [build log](build.txt).

*Integration note: This is a report contribution, not the final team report. Renumber Table E4-1 and Figure E4-1 when integrating with E1–E3; preserve the numerical values and limitations.*
