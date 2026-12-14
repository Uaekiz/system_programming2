#!/usr/bin/env bash
# Student 3 contribution: mandatory scenarios 8, 9 and 10.
# Usage: bash tests/test_student3_required.sh [built-code-root] [e4-evidence-dir]
set -Eeuo pipefail
export LC_ALL=C
umask 022
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd -- "${1:-$SCRIPT_DIR/..}" && pwd -P)
EVIDENCE=$(cd -- "${2:-$SCRIPT_DIR/../experiments/e4}" && pwd -P)
BIN="$ROOT/minishell"
[[ -x "$BIN" && -f "$ROOT/tests/test_unlink_open.c" ]] || {
    echo '[FAIL] Build the integrated code first (make); unlink test source required.' >&2
    exit 1
}
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
scenario=setup
trap 'printf "[FAIL] Scenario %s, line %s: %s\n" "$scenario" "$LINENO" "$BASH_COMMAND" >&2' ERR
run() { "$BIN" -c "$1"; }
cd "$WORK"

scenario=8
echo '========== SCENARIO 8: FILE AND LINK OPERATIONS =========='
printf 'POSIX test data\n' > original
run 'mylink original hard'
[[ original -ef hard && $(stat -c %h original) == 2 ]]
run 'mysymlink original symbolic'
[[ -L symbolic && $(run 'myreadlink symbolic') == original ]]
cmp original symbolic
run 'mychmod 640 original'
[[ $(stat -c %a original) == 640 && $(stat -c %a hard) == 640 ]]
printf 'myumask 027\ntouch masked\nmkdir masked_dir\nmyumask\nexit\n' | "$BIN" > mask.log
[[ $(stat -c %a masked) == 640 && $(stat -c %a masked_dir) == 750 ]]
grep -Fxq '0027' mask.log
run 'myunlink hard'
[[ ! -e hard && $(stat -c %h original) == 1 ]]
run 'myunlink symbolic'
[[ ! -L symbolic && -f original ]]
printf 'POSIX test data\n' | cmp - original
echo '[PASS] Scenario 8: all six builtins and stateful umask'

scenario=9
echo '========== SCENARIO 9: OPEN DESCRIPTOR AFTER UNLINK =========='
gcc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Wpedantic -Werror \
    "$ROOT/tests/test_unlink_open.c" -o unlink_test
./unlink_test unlink_sample
[[ ! -e unlink_sample && ! -L unlink_sample ]]
echo '[PASS] Scenario 9: open descriptor remains readable after unlink'

scenario=10
echo '========== SCENARIO 10: BENCHMARK CORRECTNESS AND E4 EVIDENCE =========='
# Reproducible non-sparse binary source; 20 MiB meets the assignment minimum.
python3 - <<'PY'
from pathlib import Path
from random import Random
Path('source.bin').write_bytes(Random(30704).randbytes(20 * 1024 * 1024))
PY
configs=(sys-byte sys-buffer-128 sys-buffer-1024 sys-buffer-8192 sys-buffer-65536 stdio-char stdio-buffer-128 stdio-buffer-1024 stdio-buffer-8192 stdio-buffer-65536)
# Pre-existing oversized outputs must be truncated/recreated by the benchmark.
for config in "${configs[@]}"; do
    truncate -s 20971521 "out.$config"
done
# This is a fresh correctness run, not a replacement for the archived E4 timings.
timeout 300 "$BIN" -c 'mycat_bench source.bin out'
for config in "${configs[@]}"; do
    [[ $(stat -c %s "out.$config") == 20971520 ]]
    cmp source.bin "out.$config"
done
echo '[PASS] Fresh 20 MiB copies: 10/10 size and content checks'

# Check archived measurements independently; CSV line endings are preserved.
python3 - "$EVIDENCE" <<'PY'
import csv
import math
import re
import statistics
import sys
from pathlib import Path
p = Path(sys.argv[1])
configs = {'sys-byte': 1, 'stdio-char': 1}
configs.update({f'{method}-{n}': n for method in ('sys-buffer', 'stdio-buffer')
                for n in (128, 1024, 8192, 65536)})

def require(ok, msg):
    if not ok:
        raise SystemExit('[FAIL] E4 evidence: ' + msg)

def rows(name):
    with (p / name).open(newline='', encoding='utf-8') as f:
        return list(csv.DictReader(f))

raw, summary = rows('raw.csv'), rows('summary.csv')
require(len(raw) == 30 and len(summary) == 10, 'expected 30 raw and 10 summary rows')
require({r['configuration'] for r in raw} == set(configs), 'raw configuration coverage')
require({r['configuration'] for r in summary} == set(configs), 'summary configuration coverage')
require({int(r['sequence']) for r in raw} == set(range(1, 31)), 'sequence coverage')
sha = {r['source_sha256'] for r in raw}
require(len(sha) == 1 and re.fullmatch(r'[0-9a-f]{64}', next(iter(sha))), 'source hash consistency')
for r in raw:
    require(int(r['source_bytes']) == 20971520, 'source size')
    require(int(r['buffer_bytes']) == configs[r['configuration']], 'buffer size')
    require((r['exit_code'], r['size_ok'], r['content_ok']) == ('0', '1', '1'), 'recorded verification flags')
    require(r['source_sha256'] == r['target_sha256'], 'recorded hash mismatch')
    for metric in ('real', 'user', 'system'):
        x = float(r[metric + '_s'])
        require(math.isfinite(x) and (x > 0 if metric == 'real' else x >= 0), 'invalid timing')
for s in summary:
    config = s['configuration']
    group = sorted((r for r in raw if r['configuration'] == config), key=lambda r: int(r['run']))
    require([int(r['run']) for r in group] == [1, 2, 3], config + ': repetition coverage')
    require(int(s['buffer_bytes']) == configs[config] and s['runs'] == s['verified'] == '3', config + ': summary metadata')
    for metric in ('real', 'user', 'system'):
        values = [float(r[metric + '_s']) for r in group]
        expected = {f'{metric}_run{i}_s': v for i, v in enumerate(values, 1)}
        expected.update({metric + '_mean_s': statistics.mean(values), metric + '_sd_s': statistics.stdev(values)})
        for key, value in expected.items():
            require(math.isclose(float(s[key]), value, rel_tol=0, abs_tol=1e-9), config + ': ' + key)
env = dict(line.split(': ', 1) for line in (p / 'environment.txt').read_text().splitlines() if ': ' in line)
require(env.get('source_sha256') in sha and env.get('source_bytes') == '20971520' and env.get('verified_measurements') == '30', 'environment metadata')
print('[PASS] Archived E4: 30/30 recorded verifications; 10/10 means and sample SDs recomputed')
PY
echo '[PASS] Scenario 10: all methods and archived E4 results'
echo '[SUCCESS] Student 3 mandatory scenarios: 3/3 PASS'
