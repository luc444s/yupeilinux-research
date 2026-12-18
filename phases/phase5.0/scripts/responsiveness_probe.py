#!/usr/bin/env python3
"""Lightweight responsiveness probe for Phase 5 governor comparisons (runs on device).
Records: fixed-work single-thread CPU loop time, fork/exec latency, and GNOME Shell
D-Bus Peer.Ping round-trip. Output: JSON on stdout."""
import json, os, statistics, subprocess, sys, time
FIXED_N = 3_000_000
REPEATS = 5

def median(vals):
    return round(statistics.median(vals), 2) if vals else None

def main():
    out = {"fixed_work_n": FIXED_N, "fixed_work_ms": [], "fork_exec_ms": [], "dbus_ping_ms": []}
    # warm up
    t = time.perf_counter(); s = 0
    for i in range(200_000): s += i * i
    for _ in range(REPEATS):
        t = time.perf_counter(); s = 0
        for i in range(FIXED_N): s += i * i
        out["fixed_work_ms"].append(round((time.perf_counter() - t) * 1000.0, 2))
    for _ in range(10):
        t = time.perf_counter()
        subprocess.run(["/bin/true"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        out["fork_exec_ms"].append(round((time.perf_counter() - t) * 1000.0, 2))
    # GNOME Shell D-Bus ping as user yupei on the existing session bus
    bus = None
    try:
        gpid = subprocess.check_output(["pgrep", "-x", "gnome-shell"], text=True).split()[0]
        env = open("/proc/%s/environ" % gpid, "rb").read().split(b"\0")
        for kv in env:
            if kv.startswith(b"DBUS_SESSION_BUS_ADDRESS="):
                bus = kv.split(b"=", 1)[1].decode()
    except Exception:
        pass
    if bus:
        out["dbus_bus"] = True
        for _ in range(5):
            t = time.perf_counter()
            rc = subprocess.run(["runuser", "-u", "yupei", "--", "env",
                                 "DBUS_SESSION_BUS_ADDRESS=" + bus, "XDG_RUNTIME_DIR=/run/user/1000",
                                 "gdbus", "call", "--session", "--dest", "org.gnome.Shell",
                                 "--object-path", "/org/gnome/Shell", "--method",
                                 "org.freedesktop.DBus.Peer.Ping"],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
            dt = round((time.perf_counter() - t) * 1000.0, 2)
            if rc == 0:
                out["dbus_ping_ms"].append(dt)
    else:
        out["dbus_bus"] = False
    out["fixed_work_median_ms"] = median(out["fixed_work_ms"])
    out["fork_exec_median_ms"] = median(out["fork_exec_ms"])
    out["dbus_ping_median_ms"] = median(out["dbus_ping_ms"])
    out["governors"] = {os.path.basename(p): open(p + "/scaling_governor").read().strip()
                        for p in sorted(__import__("glob").glob("/sys/devices/system/cpu/cpufreq/policy*"))}
    out["timestamp"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    print(json.dumps(out))
if __name__ == "__main__":
    main()
