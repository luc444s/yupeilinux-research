#!/usr/bin/env python3
"""Compare two key=value snapshots produced by bench-snapshot.sh."""
import sys
from pathlib import Path


def parse(path):
    d = {}
    for line in Path(path).read_text().splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            try:
                d[k] = float(v)
            except ValueError:
                d[k] = v
    return d


def main():
    if len(sys.argv) != 3:
        raise SystemExit(f"usage: {sys.argv[0]} BEFORE AFTER")
    b, a = parse(sys.argv[1]), parse(sys.argv[2])
    keys = [
        "meminfo.MemAvailable", "meminfo.AnonPages", "meminfo.Cached",
        "vmstat.pswpin", "vmstat.pswpout", "vmstat.pgmajfault",
        "vmstat.workingset_refault_anon",
        "zram.mm.orig_data_size", "zram.mm.compr_data_size",
        "zram.mm.mem_used_total", "zram.reads", "zram.writes",
        "damon.stats.nr_tried", "damon.stats.sz_tried",
        "damon.stats.nr_applied", "damon.stats.sz_applied",
        "daemon.utime_ticks", "daemon.stime_ticks",
        "kdamond.utime_ticks", "kdamond.stime_ticks",
    ]
    for k in keys:
        if k in b and k in a:
            print(f"{k:34} {b[k]:>14} -> {a[k]:>14}  delta={a[k] - b[k]:+g}")


if __name__ == "__main__":
    main()
