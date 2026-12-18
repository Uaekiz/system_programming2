#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_DIR="$ROOT_DIR/experiments/e2_e3"
cd "$ROOT_DIR"

if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: python3 bulunamadi." >&2
    exit 1
fi

mkdir -p "$OUT_DIR"
TMPDIR="$(mktemp -d)"

cleanup() {
    chmod -R u+rwx "$TMPDIR" 2>/dev/null || true
    rm -rf "$TMPDIR"
}
trap cleanup EXIT

# 1) Ortam ve Derleme Kaydi
{
    echo "Date: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Kernel: $(uname -srmo)"
    echo "Compiler: $(gcc --version | head -n 1)"
    echo "CPU: $(grep -m1 'model name' /proc/cpuinfo || echo 'unknown')"
    echo "Filesystem (TMPDIR): $(df -T "$TMPDIR" | tail -n 1)"
    echo "Timing method: External Python harness using time.perf_counter() (wall/real) and POSIX os.wait4() rusage (user/system) over ./minishell (stdin pipe)"
    echo "Cache condition: Warm-cache (1 untimed warm-up pass before 5 measured repeats per E2 scenario)"
    echo "Repeats per E2 configuration: 5"
} > "$OUT_DIR/environment.txt"

make clean > "$OUT_DIR/build.txt" 2>&1
make CFLAGS="-std=c11 -Wall -Wextra -Wpedantic -Werror -O2 -Iinclude" >> "$OUT_DIR/build.txt" 2>&1

# 2) E2 ve E3 Deneylerini Yuksek Cozunurlukle Calistir
python3 - "$ROOT_DIR" "$TMPDIR" "$OUT_DIR" << 'PYEOF'
import csv
import os
import re
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path

root_dir = Path(sys.argv[1])
tmp_dir = Path(sys.argv[2])
out_dir = Path(sys.argv[3])
minishell_bin = str(root_dir / "minishell")

PAYLOAD_128 = b"A" * 128
PAYLOAD_4K = b"B" * 4096
PAYLOAD_64K = b"C" * 65536

RE_STATS = re.compile(
    r"Regular files:\s*(\d+)\s*\|\s*Hard-links skipped:\s*(\d+)\s*\|\s*Directories:\s*(\d+)\s*\|\s*Errors:\s*(\d+)"
)
RE_BYTES = re.compile(r"Total logical size:\s*(\d+)\s*bytes")


def write_file(path: Path, data: bytes) -> None:
    with open(path, "wb") as f:
        f.write(data)


def run_minishell_mydu(target: Path, disable_inode: bool = False):
    out_file = tmp_dir / "cmd_out.txt"
    cmd = f"mydu {'-n ' if disable_inode else ''}{target} > {out_file} 2>/dev/null\nexit\n"

    t0 = time.perf_counter()
    proc = subprocess.Popen(
        [minishell_bin],
        stdin=subprocess.PIPE,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    assert proc.stdin is not None
    proc.stdin.write(cmd.encode("utf-8"))
    proc.stdin.close()

    _, status, rusage = os.wait4(proc.pid, 0)
    t1 = time.perf_counter()
    proc.returncode = os.WEXITSTATUS(status) if os.WIFEXITED(status) else -1

    text = out_file.read_text(encoding="utf-8", errors="replace")
    m_stats = RE_STATS.search(text)
    m_bytes = RE_BYTES.search(text)
    if not m_stats or not m_bytes:
        raise RuntimeError(f"mydu ciktisi ayristirilamadi ({target}):\n{text}")

    return {
        "real_s": t1 - t0,
        "user_s": rusage.ru_utime,
        "sys_s": rusage.ru_stime,
        "files": int(m_stats.group(1)),
        "skipped_hl": int(m_stats.group(2)),
        "dirs": int(m_stats.group(3)),
        "errors": int(m_stats.group(4)),
        "bytes": int(m_bytes.group(1)),
    }


def safe_rmtree(path: Path) -> None:
    if not path.exists():
        return
    for dirpath, dirnames, _ in os.walk(path):
        os.chmod(dirpath, 0o755)
        for d in dirnames:
            try:
                os.chmod(os.path.join(dirpath, d), 0o755)
            except OSError:
                pass
    shutil.rmtree(path)


# -------------------- E2 Test Agaci Ureticileri --------------------
def build_shallow(base: Path, n_files: int) -> None:
    base.mkdir(parents=True)
    for i in range(n_files):
        write_file(base / f"f_{i:05d}.bin", PAYLOAD_128)


def build_balanced_20k(base: Path) -> None:
    # Derinlik 4: 10 x 10 x 10 = 1000 yaprak dizin x 20 dosya = 20000 dosya
    idx = 0
    for a in range(10):
        for b in range(10):
            for c in range(10):
                leaf = base / f"a{a}" / f"b{b}" / f"c{c}"
                leaf.mkdir(parents=True, exist_ok=True)
                for _ in range(20):
                    write_file(leaf / f"f_{idx:05d}.bin", PAYLOAD_128)
                    idx += 1


def build_deep(base: Path, depth: int, per_level: int) -> None:
    cur = base
    cur.mkdir(parents=True)
    for level in range(1, depth + 1):
        cur = cur / f"L{level:03d}"
        cur.mkdir()
        for k in range(per_level):
            write_file(cur / f"f_{level:03d}_{k:03d}.bin", PAYLOAD_128)


def build_errors_5k(base: Path) -> None:
    base.mkdir(parents=True)
    for g in range(10):
        sub = base / f"ok_{g}"
        sub.mkdir()
        for k in range(500):
            write_file(sub / f"f_{k:03d}.bin", PAYLOAD_128)
    for e in range(10):
        bad = base / f"noaccess_{e}"
        bad.mkdir()
        write_file(bad / "hidden.bin", PAYLOAD_128)
        os.chmod(bad, 0o000)


e2_specs = [
    ("e2_shallow_1000",     1,   1000,  lambda p: build_shallow(p, 1000)),
    ("e2_shallow_5000",     1,   5000,  lambda p: build_shallow(p, 5000)),
    ("e2_shallow_20000",    1,   20000, lambda p: build_shallow(p, 20000)),
    ("e2_shallow_40000",    1,   40000, lambda p: build_shallow(p, 40000)),
    ("e2_balanced_d4_20000", 4,  20000, build_balanced_20k),
    ("e2_deep_500_low",     500, 500,   lambda p: build_deep(p, 500, 1)),
    ("e2_deep_200_20000",   200, 20000, lambda p: build_deep(p, 200, 100)),
    ("e2_errors_5000",      2,   5000,  build_errors_5k),
]

REPEATS = 5
e2_raw_rows = []
e2_summary_rows = []

for name, depth, target_files, builder in e2_specs:
    tree_path = tmp_dir / name
    builder(tree_path)

    # Warm-up (kaydedilmez)
    run_minishell_mydu(tree_path, disable_inode=False)

    reals, users, syss = [], [], []
    last_res = None
    for r in range(1, REPEATS + 1):
        res = run_minishell_mydu(tree_path, disable_inode=False)
        last_res = res
        reals.append(res["real_s"])
        users.append(res["user_s"])
        syss.append(res["sys_s"])
        e2_raw_rows.append({
            "scenario": name,
            "depth": depth,
            "target_files": target_files,
            "run": r,
            "real_s": f"{res['real_s']:.6f}",
            "user_s": f"{res['user_s']:.6f}",
            "sys_s": f"{res['sys_s']:.6f}",
            "counted_files": res["files"],
            "counted_dirs": res["dirs"],
            "errors": res["errors"],
            "bytes": res["bytes"],
        })

    assert last_res is not None
    e2_summary_rows.append({
        "scenario": name,
        "depth": depth,
        "counted_files": last_res["files"],
        "counted_dirs": last_res["dirs"],
        "errors": last_res["errors"],
        "real_mean_s": f"{statistics.mean(reals):.6f}",
        "real_std_s": f"{statistics.stdev(reals):.6f}",
        "user_mean_s": f"{statistics.mean(users):.6f}",
        "sys_mean_s": f"{statistics.mean(syss):.6f}",
    })

    # Diski ve inode'u temiz tutmak icin agaci hemen kaldir
    safe_rmtree(tree_path)

with open(out_dir / "e2_raw.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(e2_raw_rows[0].keys()))
    w.writeheader()
    w.writerows(e2_raw_rows)

with open(out_dir / "e2_summary.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(e2_summary_rows[0].keys()))
    w.writeheader()
    w.writerows(e2_summary_rows)

# -------------------- E3 Test Agaclari (RQ3 & H3) --------------------
def build_e3_c0(base: Path) -> None:
    (base / "sub").mkdir(parents=True)
    for i in range(100):
        write_file(base / f"u_{i:03d}.bin", PAYLOAD_4K)


def build_e3_hl(base: Path, n_files: int, n_links_per_file: int, payload: bytes, nested: bool = False) -> None:
    base.mkdir(parents=True)
    link_dirs = []
    for s in range(n_links_per_file):
        d = (base / f"nested_{s}" / "inner") if nested else (base / f"links_{s}")
        d.mkdir(parents=True)
        link_dirs.append(d)
    for i in range(n_files):
        src = base / f"u_{i:03d}.bin"
        write_file(src, payload)
        for d in link_dirs:
            os.link(src, d / f"hl_{i:03d}.bin")


e3_specs = [
    ("e3_c0_no_hl",      100, 0,   100 * 4096,  build_e3_c0),
    ("e3_c1_hl_1x",      100, 100, 100 * 4096,  lambda p: build_e3_hl(p, 100, 1, PAYLOAD_4K)),
    ("e3_c2_hl_3x",      100, 300, 100 * 4096,  lambda p: build_e3_hl(p, 100, 3, PAYLOAD_4K)),
    ("e3_c3_hl_5x_64k",  50,  250, 50 * 65536,  lambda p: build_e3_hl(p, 50, 5, PAYLOAD_64K, nested=True)),
]

e3_rows = []
for name, ufiles, hl_added, exp_bytes, builder in e3_specs:
    tree_path = tmp_dir / name
    builder(tree_path)

    on_res = run_minishell_mydu(tree_path, disable_inode=False)
    off_res = run_minishell_mydu(tree_path, disable_inode=True)

    dev_bytes = off_res["bytes"] - exp_bytes
    dev_pct = (dev_bytes / exp_bytes) * 100.0
    e3_rows.append({
        "scenario": name,
        "unique_files": ufiles,
        "hardlinks_added": hl_added,
        "expected_bytes": exp_bytes,
        "mydu_on_bytes": on_res["bytes"],
        "mydu_off_bytes": off_res["bytes"],
        "on_skipped_hl": on_res["skipped_hl"],
        "deviation_bytes": dev_bytes,
        "deviation_pct": f"{dev_pct:.2f}",
        "on_exact_match": "YES" if on_res["bytes"] == exp_bytes else "NO",
    })
    safe_rmtree(tree_path)

with open(out_dir / "e3_summary.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(e3_rows[0].keys()))
    w.writeheader()
    w.writerows(e3_rows)
PYEOF

echo "Tamamlandi! Ciktilar: $OUT_DIR"
cat "$OUT_DIR/e2_summary.csv"
echo ""
cat "$OUT_DIR/e3_summary.csv"