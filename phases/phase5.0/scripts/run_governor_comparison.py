#!/usr/bin/env python3
"""Phase 5.0 Checkpoint 5.3 governor comparison orchestrator (host side).
Uploads yupei-power-report + responsiveness_probe to the device over USB-NCM
telnet and runs 3 measurement runs per governor under unchanged conditions."""
import base64, json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
import yupei_remote as yr

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EV = os.path.join(BASE, "evidence")
GOVS = ["performance", "walt", "schedutil", "powersave"]
RUNS = 3
DURATION = 30
INTERVAL = 5
STABILIZE_S = 20
BETWEEN_RUNS_S = 8

def upload_assets():
    tool = open(os.path.join(BASE, "scripts/yupei-power-report")).read()
    probe = open(os.path.join(BASE, "scripts/responsiveness_probe.py")).read()
    t64 = base64.b64encode(tool.encode()).decode()
    p64 = base64.b64encode(probe.encode()).decode()
    script = (
        "set -e\n"
        "echo " + t64 + " | base64 -d > /tmp/yupei-power-report\n"
        "chmod +x /tmp/yupei-power-report\n"
        "echo " + p64 + " | base64 -d > /tmp/responsiveness_probe.py\n"
        "chmod +x /tmp/responsiveness_probe.py\n"
        "echo uploaded\n"
    )
    return yr.run_script(script, timeout=30)

CONDITIONS_PY = r"""
import glob, json, os, subprocess
def rd(p):
    try: return open(p).read().strip()
    except OSError: return None
out = {
 "brightness": rd("/sys/class/backlight/panel0-backlight/brightness"),
 "max_brightness": rd("/sys/class/backlight/panel0-backlight/max_brightness"),
 "bl_power": rd("/sys/class/backlight/panel0-backlight/bl_power"),
 "connector_status": rd("/sys/class/drm/card0-DSI-1/status"),
 "wlan_operstate": rd("/sys/class/net/wlan0/operstate"),
 "rfkill": subprocess.run(["rfkill","list"],capture_output=True,text=True).stdout,
 "governors": {os.path.basename(p): rd(p+"/scaling_governor") for p in sorted(glob.glob("/sys/devices/system/cpu/cpufreq/policy*"))},
 "remoteproc0": rd("/sys/class/remoteproc/remoteproc0/state"),
 "fg_vbatt": rd("/sys/class/xm_power/fg_master/vbatt"),
 "fg_ibatt": rd("/sys/class/xm_power/fg_master/ibatt"),
 "uptime": rd("/proc/uptime"),
 "systemd": subprocess.run(["systemctl","is-system-running"],capture_output=True,text=True).stdout.strip(),
 "failed_units": len(subprocess.run(["systemctl","--failed","--no-legend"],capture_output=True,text=True).stdout.strip().splitlines()),
}
print(json.dumps(out))
"""

def get_conditions():
    script = "python3 - <<'PYCODE'\n" + CONDITIONS_PY + "\nPYCODE\n"
    out = yr.run_script(script, timeout=20)
    i = out.find('{"brightness"')
    j = out.rfind('}')
    return json.loads(out[i:j+1])

def set_governor(gov):
    script = (
        "set -e\n"
        "for p in /sys/devices/system/cpu/cpufreq/policy*; do\n"
        "  echo GOVERNOR > $p/scaling_governor\n"
        "done\n"
        "sleep 0.2\n"
        "for p in /sys/devices/system/cpu/cpufreq/policy*; do echo \"$(basename $p)=$(cat $p/scaling_governor)\"; done\n"
    ).replace("GOVERNOR", gov)
    return yr.run_script(script, timeout=15).replace("root@yupei:/# ", "").strip()

def run_one(gov, rep):
    scen = "phase5.3_%s_run%d_br307_120hz_usb_wifi_down" % (gov, rep)
    script = (
        "/tmp/yupei-power-report --scenario " + scen + " --interval %d --duration %d --compact > /tmp/_r.json 2>/tmp/_r.err\n" % (INTERVAL, DURATION) +
        "python3 /tmp/responsiveness_probe.py > /tmp/_p.json 2>/tmp/_p.err\n"
        "echo __REPORT_BEGIN__\ncat /tmp/_r.json\necho\n"
        "echo __REPORT_END__\n"
        "echo __PROBE_BEGIN__\ncat /tmp/_p.json\necho\n"
        "echo __PROBE_END__\n"
    )
    out = yr.run_script(script, timeout=55)
    r0 = out.rfind("__REPORT_BEGIN__"); r1 = out.rfind("__REPORT_END__")
    p0 = out.rfind("__PROBE_BEGIN__"); p1 = out.rfind("__PROBE_END__")
    if min(r0, r1, p0, p1) < 0:
        raise RuntimeError("markers missing: " + out[:1000])
    report = json.loads(out[r0+len("__REPORT_BEGIN__"):r1].replace("\x00", "").strip())
    probe = json.loads(out[p0+len("__PROBE_BEGIN__"):p1].replace("\x00", "").strip())
    return report, probe

def main():
    os.makedirs(EV, exist_ok=True)
    print("uploading assets...", flush=True)
    print(upload_assets().replace("root@yupei:/# ", "")[:200], flush=True)
    before = get_conditions()
    json.dump(before, open(os.path.join(EV, "phase5.3_conditions_before.json"), "w"), indent=1)
    print("conditions before:", json.dumps(before), flush=True)
    for gov in GOVS:
        print("=== setting governor %s ===" % gov, flush=True)
        print(set_governor(gov), flush=True)
        time.sleep(STABILIZE_S)
        for rep in range(1, RUNS + 1):
            t0 = time.time()
            report, probe = run_one(gov, rep)
            rp = os.path.join(EV, "phase5.3_governor_%s_run%d.json" % (gov, rep))
            pp = os.path.join(EV, "phase5.3_probe_%s_run%d.json" % (gov, rep))
            json.dump(report, open(rp, "w"), indent=1)
            json.dump(probe, open(pp, "w"), indent=1)
            s = report["summary"]
            bp = s["battery_power_mW"]
            print("[%s run%d] %.1fs mean_mW=%s cpu%%=%s irq/s=%s probe_work=%sms dbus=%sms" % (
                gov, rep, time.time()-t0, bp["mean_discharge_mW"], s["cpu_util_pct_mean"],
                s["interrupts_per_s_mean"], probe["fixed_work_median_ms"], probe["dbus_ping_median_ms"]), flush=True)
            time.sleep(BETWEEN_RUNS_S)
    print("=== restoring performance ===", flush=True)
    print(set_governor("performance"), flush=True)
    after = get_conditions()
    json.dump(after, open(os.path.join(EV, "phase5.3_conditions_after.json"), "w"), indent=1)
    print("conditions after:", json.dumps(after), flush=True)

if __name__ == "__main__":
    main()
