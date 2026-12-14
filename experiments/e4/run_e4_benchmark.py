#!/usr/bin/env python3
"""Run the Student 3 E4 copy experiment on Linux, from the repository root."""
import csv
import hashlib
import math
import os
import platform
import random
import resource
import shlex
import statistics
import subprocess
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from xml.sax.saxutils import escape

SIZE = 20 * 1024 * 1024
REPEATS = 3
SEED = 30704
CFLAGS = '-std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror -g -Iinclude'
CONFIGS = [('sys-byte', 1, 'sys-byte'),
           *[(f'sys-buffer-{n}', n, f'sys-buffer {n}') for n in (128, 1024, 8192, 65536)],
           ('stdio-char', 1, 'stdio-char'),
           *[(f'stdio-buffer-{n}', n, f'stdio-buffer {n}') for n in (128, 1024, 8192, 65536)]]


def command(args, cwd):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def equal_files(a, b):
    if a.stat().st_size != b.stat().st_size:
        return False
    with a.open('rb') as fa, b.open('rb') as fb:
        while True:
            aa, bb = fa.read(1024 * 1024), fb.read(1024 * 1024)
            if aa != bb:
                return False
            if not aa:
                return True


def warm_source(source):
    with source.open('rb') as f:
        while f.read(1024 * 1024):
            pass


def save_chart(path, rows):
    # A log axis makes the fast buffered methods visible beside byte-level I/O.
    vals = [float(r['real_mean_s']) for r in rows]
    lo = math.floor(math.log10(min(vals)))
    hi = max(lo + 1, math.ceil(math.log10(max(vals))))
    left, right = 230, 830
    def x(v):
        return left + (math.log10(v) - lo) / (hi - lo) * (right-left)
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1050" height="560" viewBox="0 0 1050 560">',
           '<rect width="1050" height="560" fill="white"/>',
           '<g font-family="Arial,sans-serif" fill="#17283b">',
           '<text x="24" y="34" font-size="23" font-weight="bold">E4 — Mean elapsed copy time</text>',
           f'<text x="24" y="58" font-size="14">20 MiB source | {REPEATS} runs per configuration | seconds (log scale)</text>']
    for e in range(lo, hi + 1):
        xx = x(10**e)
        svg += [f'<line x1="{xx:.2f}" y1="82" x2="{xx:.2f}" y2="490" stroke="#d8dfe8"/>',
                f'<text x="{xx:.2f}" y="512" text-anchor="middle" font-size="12">{10**e:g}</text>']
    for i, (r,v) in enumerate(zip(rows, vals)):
        y = 88 + i * 39
        col = '#246d98' if r['configuration'].startswith('sys') else '#3a876d'
        xx = x(v)
        svg += [f'<text x="218" y="{y+19}" text-anchor="end" font-size="14">{escape(r["configuration"])}</text>',
                f'<rect x="{left}" y="{y}" width="{max(0,xx-left):.2f}" height="25" rx="2" fill="{col}"/>',
                f'<circle cx="{xx:.2f}" cy="{y+12.5}" r="3" fill="{col}"/>',
                f'<text x="{xx+8:.2f}" y="{y+18}" font-size="13">{v:.6f} s</text>']
    svg += ['<text x="530" y="540" text-anchor="middle" font-size="14">Mean real time (s)</text>', '</g></svg>']
    path.write_text('\n'.join(svg), encoding='utf-8')


def main():
    if platform.system() != 'Linux' or os.geteuid() == 0:
        raise SystemExit('Run this script in Linux/WSL as your normal user, not root.')
    repo = Path.cwd().resolve()
    if not (repo / 'Makefile').is_file() or not (repo / 'src/file_ops.c').is_file():
        raise SystemExit('Run from the system_programming2 repository root.')
    if command(['git', 'status', '--porcelain', '--untracked-files=no'], repo):
        raise SystemExit('Tracked repository files are modified; commit or inspect them first.')
    branch = command(['git','branch','--show-current'], repo)
    commit = command(['git','rev-parse','HEAD'], repo)
    root = Path.home() / 'e4-results'
    root.mkdir(exist_ok=True)
    if root.stat().st_dev != repo.stat().st_dev:
        raise SystemExit('Result directory and repository must be on the same filesystem.')
    stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')
    out = Path(tempfile.mkdtemp(prefix=f'E4-{stamp}-', dir=root))
    print(f'Results: {out}', flush=True)
    with (out/'build.txt').open('w') as log:
        subprocess.run(['make','clean'], cwd=repo, stdout=log, stderr=subprocess.STDOUT, check=True)
        subprocess.run(['make',f'CFLAGS={CFLAGS}'], cwd=repo, stdout=log, stderr=subprocess.STDOUT, check=True)
    binary = repo/'minishell'
    metadata = {
        'utc_start': datetime.now(timezone.utc).isoformat(), 'branch': branch, 'commit': commit,
        'kernel': platform.release(), 'architecture': platform.machine(),
        'os': Path('/etc/os-release').read_text().strip(),
        'hardware': command(['lscpu'], repo), 'memory': command(['free','-h'], repo),
        'filesystem': command(['df','-T',str(out)], repo),
        'compiler': command(['gcc','--version'], repo).splitlines()[0], 'cflags': CFLAGS,
        'source_bytes': SIZE, 'repetitions_per_configuration': REPEATS, 'random_seed': SEED,
        'source_generation': 'Python random.Random(seed).randbytes; deterministic binary source',
        'run_order': 'Seeded shuffle of all ten configurations separately in each round',
        'cache_policy': 'Read source fully before each run; warm-cache experiment; no global cache drops or sync',
        'timing': 'Python time.perf_counter_ns around subprocess.run; user/system from resource.getrusage(RUSAGE_CHILDREN) deltas; one child per measurement',
        'measurement_command': './minishell -c "mycat_bench source.bin TARGET METHOD [BUFFER]" (absolute binary path; temporary working directory)',
        'timing_scope': 'Process startup, parse, open, copy, stdio fflush, close, process exit; excludes data generation, source warming and validation',
        'durability': 'No fsync in measured program; measures copy into OS/page cache and close, not durable media throughput',
        'buffer_interpretation': 'stdio block sizes are application-level fread/fwrite sizes; libc internal buffering remains enabled; stdio-char is one character per call',
        'verification': 'Compare size, every byte and SHA-256 outside timed region; separate new target per measurement; temporary files removed',
    }
    def save_meta():
        (out/'environment.txt').write_text('\n\n'.join(f'{k}: {v}' for k,v in metadata.items())+'\n', encoding='utf-8')
    save_meta()
    (out/'run_e4_benchmark.py').write_bytes(Path(__file__).read_bytes())
    raw_fields = ['run','sequence','configuration','buffer_bytes','source_bytes','real_s','user_s','system_s','exit_code','size_ok','content_ok','source_sha256','target_sha256']
    rows = []
    order_rng = random.Random(SEED)
    with tempfile.TemporaryDirectory(prefix='data-', dir=out) as data_dir, (out/'raw.csv').open('w', newline='') as raw:
        work = Path(data_dir)
        source = work/'source.bin'
        rng = random.Random(SEED)
        with source.open('xb') as f:
            for _ in range(SIZE//(1024*1024)):
                f.write(rng.randbytes(1024*1024))
        if source.stat().st_size != SIZE:
            raise RuntimeError('Unexpected source file size')
        source_hash = digest(source)
        metadata['source_sha256'] = source_hash
        save_meta()
        writer = csv.DictWriter(raw, fieldnames=raw_fields)
        writer.writeheader(); raw.flush()
        print(f'Source: {SIZE} bytes | SHA-256: {source_hash}', flush=True)
        for rep in range(1, REPEATS+1):
            order = list(CONFIGS)
            order_rng.shuffle(order)
            for label, buf, method in order:
                target = work/f'run{rep}-{label}.bin'
                warm_source(source)
                cmd = [str(binary), '-c', f'mycat_bench source.bin {target.name} {method}']
                before = resource.getrusage(resource.RUSAGE_CHILDREN)
                start = time.perf_counter_ns()
                proc = subprocess.run(cmd, cwd=work, capture_output=True, text=True)
                end = time.perf_counter_ns()
                after = resource.getrusage(resource.RUSAGE_CHILDREN)
                real = (end-start)/1e9
                user = after.ru_utime-before.ru_utime
                system = after.ru_stime-before.ru_stime
                size_ok = target.is_file() and target.stat().st_size == SIZE
                content_ok = size_ok and equal_files(source, target)
                target_hash = digest(target) if target.is_file() else ''
                ok = proc.returncode == 0 and size_ok and content_ok and source_hash == target_hash
                row = dict(run=rep,sequence=len(rows)+1,configuration=label,buffer_bytes=buf,source_bytes=SIZE,
                           real_s=f'{real:.9f}',user_s=f'{user:.6f}',system_s=f'{system:.6f}',exit_code=proc.returncode,
                           size_ok=int(size_ok),content_ok=int(content_ok),source_sha256=source_hash,target_sha256=target_hash)
                rows.append(row); writer.writerow(row); raw.flush()
                print(f'[{len(rows):02d}/{len(CONFIGS)*REPEATS}] {label:20} run={rep} real={real:.6f}s user={user:.6f}s system={system:.6f}s {"PASS" if ok else "FAIL"}', flush=True)
                if not ok:
                    (out/'failure.txt').write_text(f'{shlex.join(cmd)}\n{proc.stdout}\n{proc.stderr}',encoding='utf-8')
                    raise RuntimeError('Copy or verification failed; see raw.csv and failure.txt')
                target.unlink()
        if digest(source) != source_hash:
            raise RuntimeError('Source changed during experiment')
    summary = []
    for label, buf, _ in CONFIGS:
        group = sorted((r for r in rows if r['configuration']==label), key=lambda r:r['run'])
        assert len(group)==REPEATS
        record = {'configuration':label,'buffer_bytes':buf,'runs':len(group),'verified':sum(int(r['content_ok']) for r in group)}
        for metric in ('real','user','system'):
            values = [float(r[f'{metric}_s']) for r in group]
            record.update({f'{metric}_run{i+1}_s':f'{v:.9f}' for i,v in enumerate(values)})
            record[f'{metric}_mean_s'] = f'{statistics.mean(values):.9f}'
            record[f'{metric}_sd_s'] = f'{statistics.stdev(values):.9f}'
        summary.append(record)
    with (out/'summary.csv').open('w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(summary[0])); w.writeheader(); w.writerows(summary)
    save_chart(out/'mean_real_time.svg', summary)
    metadata['utc_end'] = datetime.now(timezone.utc).isoformat()
    metadata['verified_measurements'] = len(rows)
    save_meta()
    print('\n========== E4 MEANS (seconds) ==========', flush=True)
    print(f'{"Configuration":22} {"Real":>12} {"User":>12} {"System":>12}')
    for r in summary:
        print(f'{r["configuration"]:22} {float(r["real_mean_s"]):12.6f} {float(r["user_mean_s"]):12.6f} {float(r["system_mean_s"]):12.6f}')
    print(f'\n[SUCCESS] {len(rows)}/{len(CONFIGS)*REPEATS} measurements verified')
    print(f'Results: {out}')


if __name__ == '__main__':
    main()
