#!/usr/bin/env python3
"""Generate Figure E1-1: Byte routing across targets by redirection operator order."""
import csv
from pathlib import Path
import matplotlib.pyplot as plt

OUT_DIR = Path(__file__).resolve().parent
rows = list(csv.DictReader((OUT_DIR / "e1_results.csv").open(encoding="utf-8")))

# Focus on the 7 stdout/stderr ordering scenarios (E1-01 to E1-07) for clean comparison
order_rows = [r for r in rows if r["scenario_id"] in {
    "E1-01", "E1-02", "E1-03", "E1-04", "E1-05", "E1-06", "E1-07"
}]

labels = [f"{r['scenario_id']}\n{r['operator_order']}" for r in order_rows]
t_out = [int(r["term_stdout_bytes"]) for r in order_rows]
t_err = [int(r["term_stderr_bytes"]) for r in order_rows]
f_out = [int(r["file1_bytes"]) for r in order_rows]
f_err = [int(r["file2_bytes"]) for r in order_rows]

x = list(range(len(labels)))
w = 0.20

fig, ax = plt.subplots(figsize=(11, 5.2))
b1 = ax.bar([i - 1.5 * w for i in x], t_out, width=w, label="Terminal stdout (inherited FD 1)")
b2 = ax.bar([i - 0.5 * w for i in x], t_err, width=w, label="Terminal stderr (inherited FD 2)")
b3 = ax.bar([i + 0.5 * w for i in x], f_out, width=w, label="Primary output file (out.txt)")
b4 = ax.bar([i + 1.5 * w for i in x], f_err, width=w, label="Error output file (err.txt)")

for bars in (b1, b2, b3, b4):
    for bar in bars:
        h = bar.get_height()
        if h > 0:
            ax.text(
                bar.get_x() + bar.get_width() / 2.0,
                h + 0.4,
                f"{int(h)} B",
                ha="center",
                va="bottom",
                fontsize=8,
            )

# Highlight the H4 contrast pair (E1-02 vs E1-03)
ax.axvspan(0.55, 2.45, color="#fef3c7", alpha=0.35, zorder=0)
ax.text(1.5, 25.2, "H4 Key Comparison (Order Reversal)", ha="center", va="bottom",
        fontsize=9, fontweight="bold", color="#92400e")

ax.set_xticks(x)
ax.set_xticklabels(labels, fontsize=9)
ax.set_ylim(0, 32)
ax.set_ylabel("Bytes Routed to Target (bytes)")
ax.set_title("Experiment E1: Output Routing by Redirection Operator Order (11 B stdout + 11 B stderr)")
ax.legend(loc="upper right", fontsize=8.5)
ax.grid(axis="y", linestyle="--", alpha=0.5)
fig.tight_layout()
fig.savefig(OUT_DIR / "e1_redirection_routing.png", dpi=200)
plt.close(fig)
print("[PASS] Chart generated: experiments/e1/e1_redirection_routing.png")
