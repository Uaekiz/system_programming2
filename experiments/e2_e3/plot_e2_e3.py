#!/usr/bin/env python3
import csv
from pathlib import Path
import matplotlib.pyplot as plt

OUT_DIR = Path(__file__).resolve().parent

# --- Grafik 1: E2 Tarama Suresi (Real / User / System, ms) ---
e2_rows = list(csv.DictReader((OUT_DIR / "e2_summary.csv").open()))
labels = [r["scenario"].replace("e2_", "") for r in e2_rows]
reals_ms = [float(r["real_mean_s"]) * 1000.0 for r in e2_rows]
stds_ms = [float(r["real_std_s"]) * 1000.0 for r in e2_rows]
users_ms = [float(r["user_mean_s"]) * 1000.0 for r in e2_rows]
syss_ms = [float(r["sys_mean_s"]) * 1000.0 for r in e2_rows]

x = list(range(len(labels)))
w = 0.27

plt.figure(figsize=(11, 5.5))
bars_real = plt.bar([i - w for i in x], reals_ms, width=w, yerr=stds_ms, capsize=3, label="Real (ms)")
plt.bar(x, users_ms, width=w, label="User (ms)")
plt.bar([i + w for i in x], syss_ms, width=w, label="System (ms)")

y_offset = max(reals_ms) * 0.02 if reals_ms else 0.5
for bar, val, std in zip(bars_real, reals_ms, stds_ms):
    plt.text(
        bar.get_x() + bar.get_width() / 2,
        val + std + y_offset,
        f"{val:.1f}",
        ha="center",
        va="bottom",
        fontsize=8,
    )

plt.xticks(x, labels, rotation=20, ha="right")
plt.ylabel("Tarama Suresi (ms)")
plt.title("Deney E2: Dosya Sayisi ve Dizin Derinligine Gore Tarama Suresi (5 Tekrar Ort.)")
plt.legend()
plt.grid(axis="y", linestyle="--", alpha=0.5)
plt.tight_layout()
plt.savefig(OUT_DIR / "e2_traversal_time.png", dpi=200)
plt.close()

# --- Grafik 2: E3 Inode Takibi Acik vs Kapali (MiB ve Sapma %) ---
e3_rows = list(csv.DictReader((OUT_DIR / "e3_summary.csv").open()))
e3_labels = [r["scenario"].replace("e3_", "") for r in e3_rows]
exp_mib = [int(r["expected_bytes"]) / (1024 * 1024) for r in e3_rows]
on_mib = [int(r["mydu_on_bytes"]) / (1024 * 1024) for r in e3_rows]
off_mib = [int(r["mydu_off_bytes"]) / (1024 * 1024) for r in e3_rows]
dev_pct = [float(r["deviation_pct"]) for r in e3_rows]

x3 = list(range(len(e3_labels)))
w3 = 0.26

plt.figure(figsize=(9.5, 5.2))
plt.bar([i - w3 for i in x3], exp_mib, width=w3, label="Beklenen Gercek Boyut (MiB)")
plt.bar(x3, on_mib, width=w3, label="mydu - Inode Takibi ACIK (MiB)")
bars_off = plt.bar([i + w3 for i in x3], off_mib, width=w3, label="mydu -n - Inode Takibi KAPALI (MiB)")

for bar, pct in zip(bars_off, dev_pct):
    h = bar.get_height()
    plt.text(
        bar.get_x() + bar.get_width() / 2,
        h + max(off_mib) * 0.02,
        f"+{pct:.0f}%",
        ha="center",
        va="bottom",
        fontsize=9,
        fontweight="bold",
    )

plt.xticks(x3, e3_labels)
plt.ylabel("Hesaplanan Mantiksal Boyut (MiB)")
plt.title("Deney E3: Hard-Link Cift Sayimi ve Inode Takibi Etkisi (H3)")
plt.legend()
plt.grid(axis="y", linestyle="--", alpha=0.5)
plt.tight_layout()
plt.savefig(OUT_DIR / "e3_inode_deviation.png", dpi=200)
plt.close()

print("Grafikler uretildi: e2_traversal_time.png, e3_inode_deviation.png")