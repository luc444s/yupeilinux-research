#!/usr/bin/env python3
"""Measure page-in latency of swapped pages of a live process via pagemap+/proc/pid/mem."""
import os
import sys
import time
import statistics

PAGE = 4096
ENTRY = 8
PRESENT = 1 << 63
SWAPPED = 1 << 62

def main():
    if len(sys.argv) < 2:
        raise SystemExit("usage: measure_resume.py PID [max_swapped] [resident_count]")
    pid = int(sys.argv[1])
    max_swapped = int(sys.argv[2]) if len(sys.argv) > 2 else 1000
    resident_count = int(sys.argv[3]) if len(sys.argv) > 3 else 200
    with open(f"/proc/{pid}/status") as f:
        status = f.read()
    vmswap = next((int(l.split()[1]) for l in status.splitlines() if l.startswith("VmSwap:")), 0)
    rssanon = next((int(l.split()[1]) for l in status.splitlines() if l.startswith("RssAnon:")), 0)
    print(f"pid={pid} VmSwap={vmswap}kB RssAnon={rssanon}kB")
    with open(f"/proc/{pid}/maps") as f:
        maps = f.readlines()
    ranges = []
    for line in maps:
        parts = line.split()
        if len(parts) < 2 or "r" not in parts[1]:
            continue
        path = parts[5] if len(parts) >= 6 else ""
        if path and not (path.startswith("[heap") or path.startswith("[stack") or path.startswith("[anon:")):
            continue
        lo, hi = [int(x, 16) for x in parts[0].split("-")]
        ranges.append((lo & ~(PAGE - 1), hi))
    pm = open(f"/proc/{pid}/pagemap", "rb", buffering=0)
    mem = open(f"/proc/{pid}/mem", "rb", buffering=0)
    swapped = []
    resident = []
    # Only walk anonymous VMA ranges, never huge virtual address gaps.
    for lo, hi in ranges:
        va = lo
        while va < hi and (len(swapped) < max_swapped or len(resident) < resident_count):
            n_entries = min(131072, (hi - va) // PAGE)
            if n_entries <= 0:
                break
            pm.seek((va // PAGE) * ENTRY)
            data = pm.read(n_entries * ENTRY)
            if not data:
                break
            count = len(data) // ENTRY
            for i in range(count):
                e = int.from_bytes(data[i * ENTRY:(i + 1) * ENTRY], "little")
                if e & SWAPPED:
                    if len(swapped) < max_swapped:
                        swapped.append(va + i * PAGE)
                elif e & PRESENT:
                    if len(resident) < resident_count:
                        resident.append(va + i * PAGE)
                if len(swapped) >= max_swapped and len(resident) >= resident_count:
                    break
            va += count * PAGE
    pm.close()
    print(f"found_swapped={len(swapped)} found_resident={len(resident)}")

    def time_reads(addrs):
        lat = []
        t_all = time.monotonic_ns()
        for a in addrs:
            t0 = time.monotonic_ns()
            try:
                data = os.pread(mem.fileno(), PAGE, a)
                ok = len(data) == PAGE
            except OSError:
                ok = False
            t1 = time.monotonic_ns()
            if ok:
                lat.append((t1 - t0) / 1e6)
        total_ms = (time.monotonic_ns() - t_all) / 1e6
        return lat, total_ms

    if resident:
        lat, total = time_reads(resident)
        if lat:
            lat_sorted = sorted(lat)
            print(
                f"resident_pages={len(lat)} total_ms={total:.2f} "
                f"avg_us={statistics.mean(lat)*1000:.1f} "
                f"median_us={statistics.median(lat)*1000:.1f} "
                f"p95_us={lat_sorted[int(len(lat_sorted)*0.95)-1]*1000:.1f} "
                f"max_us={max(lat)*1000:.1f}"
            )
    if swapped:
        lat, total = time_reads(swapped)
        if lat:
            lat_sorted = sorted(lat)
            mb = len(lat) * PAGE / (1024 * 1024)
            print(
                f"swapped_pages={len(lat)} bytes={len(lat)*PAGE} total_ms={total:.2f} "
                f"avg_us={statistics.mean(lat)*1000:.1f} "
                f"median_us={statistics.median(lat)*1000:.1f} "
                f"p95_us={lat_sorted[int(len(lat_sorted)*0.95)-1]*1000:.1f} "
                f"max_us={max(lat)*1000:.1f} "
                f"effective_MB_s={mb/(total/1000.0) if total else 0:.2f}"
            )
    mem.close()

if __name__ == "__main__":
    main()
