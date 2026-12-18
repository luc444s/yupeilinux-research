#!/usr/bin/env python3
"""Summarize Checkpoint 5.6 raw yupei-power-report JSON runs."""
import glob, json, os, re, statistics, sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EV = os.path.join(BASE, "evidence")

def load(pattern):
    return sorted(glob.glob(os.path.join(EV, pattern)))

def summarize_files(files):
    rows = []
    for f in files:
        r = json.load(open(f))
        sm = r.get("summary", {})
        bp = sm.get("battery_power_mW", {})
        row = {
            "file": os.path.basename(f),
            "scenario": r.get("scenario"),
            "mW": bp.get("mean_discharge_mW"),
            "min": bp.get("min_discharge_mW"),
            "max": bp.get("max_discharge_mW"),
            "cpu": sm.get("cpu_util_pct_mean"),
            "irq": sm.get("interrupts_per_s_mean"),
            "wake": sm.get("wakeups_per_s_mean"),
            "gpu": sm.get("gpu_busy_pct_mean"),
            "soc": sm.get("soc_sleep"),
            "display": sm.get("display_refresh_hz"),
            "thermal": (list(sm.get("thermal_max_mC", {}).items())[:1] or [None])[0],
        }
        rows.append(row)
    return rows

def group_stats(rows):
    by = {}
    for r in rows:
        key = re.sub(r"_run\d+$", "", r["scenario"] or r["file"])
        by.setdefault(key, []).append(r)
    out = []
    for k, rs in by.items():
        pw = [r["mW"] for r in rs if r["mW"] is not None]
        out.append({
            "group": k,
            "n": len(rs),
            "runs_mW": pw,
            "mean_mW": round(statistics.mean(pw), 1) if pw else None,
            "sd_mW": round(statistics.stdev(pw), 1) if len(pw) > 1 else 0.0,
            "cpu_mean": round(statistics.mean([r["cpu"] for r in rs if r["cpu"] is not None]), 3) if any(r["cpu"] is not None for r in rs) else None,
            "irq_mean": round(statistics.mean([r["irq"] for r in rs if r["irq"] is not None]), 1) if any(r["irq"] is not None for r in rs) else None,
            "wake_mean": round(statistics.mean([r["wake"] for r in rs if r["wake"] is not None]), 2) if any(r["wake"] is not None for r in rs) else None,
            "gpu_mean": round(statistics.mean([r["gpu"] for r in rs if r["gpu"] is not None]), 2) if any(r["gpu"] is not None for r in rs) else None,
            "irq_runs": [r["irq"] for r in rs],
            "cpu_runs": [r["cpu"] for r in rs],
        })
    return out


def markdown_table(pattern="phase5.6_*.json"):
    rows = summarize_files(load(pattern))
    groups = group_stats(rows)
    print("| Scenario group | n | Runs (mW) | Mean ± SD (mW) | CPU % | IRQ/s | Wake/s | GPU % |")
    print("|---|---:|---|---:|---:|---:|---:|---:|")
    for g in groups:
        runs = " / ".join("%.1f" % x for x in g["runs_mW"] if x is not None)
        print("| %s | %d | %s | %.1f ± %.1f | %s | %s | %s | %s |" % (
            g["group"], g["n"], runs,
            g["mean_mW"] if g["mean_mW"] is not None else 0,
            g["sd_mW"] if g["sd_mW"] is not None else 0,
            g["cpu_mean"], g["irq_mean"], g["wake_mean"], g["gpu_mean"]))

if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--markdown":
        markdown_table(sys.argv[2] if len(sys.argv) > 2 else "phase5.6_*.json")
        sys.exit(0)
    pat = sys.argv[1] if len(sys.argv) > 1 else "phase5.6_*.json"
    files = load(pat)
    rows = summarize_files(files)
    groups = group_stats(rows)
    print(json.dumps({"groups": groups, "rows": rows}, indent=1))
