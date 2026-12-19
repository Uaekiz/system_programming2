#!/usr/bin/env bash
# Experiment E1 (RQ1 & H4): Left-to-right redirection ordering verification.
set -Eeuo pipefail
export LC_ALL=C
umask 022

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
OUT_DIR="$ROOT_DIR/experiments/e1"
cd "$ROOT_DIR"

command -v python3 >/dev/null || { echo "ERROR: python3 not found." >&2; exit 1; }

TMPDIR=$(mktemp -d)
trap 'rm -rf -- "$TMPDIR"' EXIT

# 1) Strict build log
make clean > "$OUT_DIR/build.txt" 2>&1
make CFLAGS='-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude' >> "$OUT_DIR/build.txt" 2>&1

# 2) Environment metadata
{
    echo "Date: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Commit: $(git rev-parse HEAD)"
    echo "Branch: $(git rev-parse --abbrev-ref HEAD)"
    echo "Kernel: $(uname -srmo)"
    echo "OS: $(grep '^PRETTY_NAME=' /etc/os-release | cut -d= -f2- | tr -d '\"')"
    echo "Compiler: $(gcc --version | head -n 1)"
    echo "CPU: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ //')"
    echo "Filesystem (TMPDIR): $(df -T "$TMPDIR" | tail -n 1)"
    echo "Timing/Capture method: Python subprocess.run capturing parent stdout/stderr pipes and target files separately; byte-for-byte cross-check against POSIX /bin/sh"
    echo "Probe program: Raw POSIX write() on FD 1 (STDOUT_MSG\\n, 11 B), FD 2 (STDERR_MSG\\n, 11 B), FD 3 (FD3_MSG\\n, 8 B), FD 9 (FD9_MSG\\n, 8 B)"
    echo "Repeats per scenario: 3"
} > "$OUT_DIR/environment.txt"

# 3) Run E1 scenarios in Python
python3 - "$ROOT_DIR" "$TMPDIR" "$OUT_DIR" << 'PYEOF'
import csv
import subprocess
import sys
from pathlib import Path

root_dir = Path(sys.argv[1])
tmp_dir = Path(sys.argv[2])
out_dir = Path(sys.argv[3])
minishell = str(root_dir / "minishell")

# Compile deterministic raw-write probe inside TMPDIR
probe_c = tmp_dir / "e1_probe.c"
probe_bin = tmp_dir / "e1_probe"
probe_c.write_text(
    r'''#include <string.h>
#include <unistd.h>

static void w(int fd, const char *s) {
    size_t n = strlen(s), off = 0;
    while (off < n) {
        ssize_t r = write(fd, s + off, n - off);
        if (r <= 0) return;
        off += (size_t)r;
    }
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--custom-fds") == 0) {
        w(1, "STDOUT_MSG\n");
        w(2, "STDERR_MSG\n");
        w(3, "FD3_MSG\n");
        w(9, "FD9_MSG\n");
        return 0;
    }
    w(1, "STDOUT_MSG\n");
    w(2, "STDERR_MSG\n");
    return 0;
}
''',
    encoding="utf-8",
)
subprocess.run(
    ["gcc", "-std=c11", "-Wall", "-Wextra", "-Wpedantic", "-Werror", str(probe_c), "-o", str(probe_bin)],
    check=True,
)

SCENARIOS = [
    ("E1-01", "Baseline (no redir)",     "{p}",                                  ["out.txt", "err.txt"]),
    ("E1-02", "> out 2>&1",              "{p} > out.txt 2>&1",                   ["out.txt", "err.txt"]),
    ("E1-03", "2>&1 > out",              "{p} 2>&1 > out.txt",                   ["out.txt", "err.txt"]),
    ("E1-04", "> out 2> err",            "{p} > out.txt 2> err.txt",             ["out.txt", "err.txt"]),
    ("E1-05", "2> err > out",            "{p} 2> err.txt > out.txt",             ["out.txt", "err.txt"]),
    ("E1-06", "2> err 1>&2",             "{p} 2> err.txt 1>&2",                  ["out.txt", "err.txt"]),
    ("E1-07", "1>&2 2> err",             "{p} 1>&2 2> err.txt",                  ["out.txt", "err.txt"]),
    ("E1-08", ">> out 2>&1 (append)",    "{p} >> out.txt 2>&1",                  ["out.txt", "err.txt"]),
    ("E1-09", "3> fd3 9> fd9",           "{p} --custom-fds 3> fd3.txt 9> fd9.txt", ["fd3.txt", "fd9.txt"]),
]

def run_once(shell_cmd, work_dir, cmd_str, seed_append=False):
    work_dir.mkdir(parents=True, exist_ok=True)
    if seed_append:
        (work_dir / "out.txt").write_text("SEED_LINE\n", encoding="utf-8")
    proc = subprocess.run(
        shell_cmd + [cmd_str],
        cwd=work_dir,
        capture_output=True,
        text=True,
        check=False,
    )
    return proc

def describe_target(token, term_out, term_err, f1_name, f1_txt, f2_name, f2_txt):
    hits = []
    if token in term_out:
        hits.append("terminal_stdout")
    if token in term_err:
        hits.append("terminal_stderr")
    if token in f1_txt:
        hits.append(f1_name)
    if token in f2_txt:
        hits.append(f2_name)
    return "+".join(hits) if hits else "none"

def compact(s):
    return s.replace("\n", "\\n") if s else "(empty)"

raw_rows = []
summary_rows = []
REPEATS = 3

for sid, label, tmpl, files in SCENARIOS:
    f1_name, f2_name = files
    cmd_str = tmpl.format(p=str(probe_bin))
    seed = (sid == "E1-08")

    # Reference POSIX /bin/sh run
    ref_dir = tmp_dir / f"ref_{sid}"
    ref_proc = run_once(["/bin/sh", "-c"], ref_dir, cmd_str, seed_append=seed)
    ref_f1 = (ref_dir / f1_name).read_text(encoding="utf-8") if (ref_dir / f1_name).exists() else ""
    ref_f2 = (ref_dir / f2_name).read_text(encoding="utf-8") if (ref_dir / f2_name).exists() else ""

    all_match = True
    last = None

    for run_idx in range(1, REPEATS + 1):
        run_dir = tmp_dir / f"ms_{sid}_r{run_idx}"
        proc = run_once([minishell, "-c"], run_dir, cmd_str, seed_append=seed)
        f1_txt = (run_dir / f1_name).read_text(encoding="utf-8") if (run_dir / f1_name).exists() else ""
        f2_txt = (run_dir / f2_name).read_text(encoding="utf-8") if (run_dir / f2_name).exists() else ""

        posix_ok = (
            proc.returncode == ref_proc.returncode
            and proc.stdout == ref_proc.stdout
            and proc.stderr == ref_proc.stderr
            and f1_txt == ref_f1
            and f2_txt == ref_f2
        )
        if not posix_ok:
            all_match = False

        # For append scenario, report newly written bytes on top of SEED_LINE\n (10 B)
        f1_bytes = len(f1_txt.encode("utf-8"))
        f2_bytes = len(f2_txt.encode("utf-8"))
        row = {
            "scenario_id": sid,
            "operator_order": label,
            "run": run_idx,
            "exit_code": proc.returncode,
            "stdout_target": describe_target("STDOUT_MSG", proc.stdout, proc.stderr, f1_name, f1_txt, f2_name, f2_txt),
            "stderr_target": describe_target("STDERR_MSG", proc.stdout, proc.stderr, f1_name, f1_txt, f2_name, f2_txt),
            "term_stdout_bytes": len(proc.stdout.encode("utf-8")),
            "term_stderr_bytes": len(proc.stderr.encode("utf-8")),
            "file1_name": f1_name,
            "file1_bytes": f1_bytes,
            "file2_name": f2_name,
            "file2_bytes": f2_bytes,
            "term_stdout_content": compact(proc.stdout),
            "term_stderr_content": compact(proc.stderr),
            "file1_content": compact(f1_txt),
            "file2_content": compact(f2_txt),
            "posix_sh_match": "YES" if posix_ok else "NO",
        }
        raw_rows.append(row)
        last = row

    assert last is not None
    summary_rows.append({
        "scenario_id": sid,
        "operator_order": label,
        "repeats": REPEATS,
        "stdout_target": last["stdout_target"],
        "stderr_target": last["stderr_target"],
        "term_stdout_bytes": last["term_stdout_bytes"],
        "term_stderr_bytes": last["term_stderr_bytes"],
        "file1_name": last["file1_name"],
        "file1_bytes": last["file1_bytes"],
        "file2_name": last["file2_name"],
        "file2_bytes": last["file2_bytes"],
        "file1_content": last["file1_content"],
        "file2_content": last["file2_content"],
        "term_stdout_content": last["term_stdout_content"],
        "term_stderr_content": last["term_stderr_content"],
        "posix_sh_match": "YES" if all_match else "NO",
    })

with open(out_dir / "e1_raw.csv", "w", newline="", encoding="utf-8") as f:
    w = csv.DictWriter(f, fieldnames=list(raw_rows[0].keys()))
    w.writeheader()
    w.writerows(raw_rows)

with open(out_dir / "e1_results.csv", "w", newline="", encoding="utf-8") as f:
    w = csv.DictWriter(f, fieldnames=list(summary_rows[0].keys()))
    w.writeheader()
    w.writerows(summary_rows)

mismatches = [r["scenario_id"] for r in summary_rows if r["posix_sh_match"] != "YES"]
if mismatches:
    raise SystemExit(f"POSIX /bin/sh mismatch in scenarios: {mismatches}")
print(f"[PASS] E1 completed: {len(raw_rows)}/{len(raw_rows)} runs matched POSIX /bin/sh exactly.")
PYEOF
