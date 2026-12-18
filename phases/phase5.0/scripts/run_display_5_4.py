#!/usr/bin/env python3
"""Phase 5.0 Checkpoint 5.4 - display blanking + 60 Hz vs 120 Hz measurements (host)."""
import base64, json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
import yupei_remote as yr

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EV = os.path.join(BASE, "evidence")
DURATION = 30
INTERVAL = 5

def b64(path):
    return base64.b64encode(open(path).read().encode()).decode()

def upload():
    s = ("echo " + b64(os.path.join(BASE, "scripts/yupei-power-report")) + " | base64 -d > /tmp/yupei-power-report\n"
         "chmod 755 /tmp/yupei-power-report\n"
         "echo " + b64(os.path.join(BASE, "scripts/yupei-display.py")) + " | base64 -d > /tmp/yupei-display.py\n"
         "chmod 755 /tmp/yupei-display.py\n"
         "echo uploaded\n")
    return yr.run_script(s, timeout=30)

DRUN_PRELUDE = r'''
gpid=$(pgrep -x gnome-shell | head -1)
bus=$(tr '\0' '\n' < /proc/$gpid/environ | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')
drun() { runuser -u yupei -- env DBUS_SESSION_BUS_ADDRESS="$bus" XDG_RUNTIME_DIR=/run/user/1000 python3 /tmp/yupei-display.py "$@"; }
'''

def display_cmd(args, wait=2, timeout=20):
    s = DRUN_PRELUDE + 'drun ' + args + '\n'
    if wait:
        s += 'sleep %d\n' % wait
    s += ('echo "dri_active=$(grep -m1 "^ *active=" /sys/kernel/debug/dri/0/state)"\n'
          'echo "dri_mode=$(grep -m1 "^ *mode:" /sys/kernel/debug/dri/0/state)"\n'
          'echo "bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power) brightness=$(cat /sys/class/backlight/panel0-backlight/brightness)"\n')
    return yr.run_script(s, timeout=timeout)

def conditions():
    s = r'''
python3 - <<'PYCODE'
import glob, json, os, subprocess
def rd(p):
    try: return open(p).read().strip()
    except OSError: return None
out = {
 "brightness": rd("/sys/class/backlight/panel0-backlight/brightness"),
 "bl_power": rd("/sys/class/backlight/panel0-backlight/bl_power"),
 "connector_status": rd("/sys/class/drm/card0-DSI-1/status"),
 "wlan_operstate": rd("/sys/class/net/wlan0/operstate"),
 "governors": {os.path.basename(p): rd(p+"/scaling_governor") for p in sorted(glob.glob("/sys/devices/system/cpu/cpufreq/policy*"))},
 "cpuidle_governor": rd("/sys/devices/system/cpu/cpuidle/current_governor"),
 "remoteproc0": rd("/sys/class/remoteproc/remoteproc0/state"),
 "uptime": rd("/proc/uptime"),
 "systemd": subprocess.run(["systemctl","is-system-running"],capture_output=True,text=True).stdout.strip(),
 "failed_units": len(subprocess.run(["systemctl","--failed","--no-legend"],capture_output=True,text=True).stdout.strip().splitlines()),
}
print(json.dumps(out))
PYCODE
'''
    out = yr.run_script(s, timeout=20)
    return json.loads(out[out.find('{"brightness"'):out.rfind('}')+1])

def run_report(label):
    s = ("/tmp/yupei-power-report --scenario " + label +
         " --interval %d --duration %d --compact > /tmp/_r.json 2>/tmp/_r.err\n" % (INTERVAL, DURATION) +
         "echo __R__; cat /tmp/_r.json; echo; echo __E__\n")
    out = yr.run_script(s, timeout=55)
    a = out.rfind("__R__"); b = out.rfind("__E__")
    if a < 0 or b < 0:
        raise RuntimeError(out[:1000])
    return json.loads(out[a+5:b].replace("\x00", "").strip())

def main():
    print(upload().replace("root@yupei:/# ", "")[:100], flush=True)
    cond_before = conditions()
    json.dump(cond_before, open(os.path.join(EV, "phase5.4_conditions_before.json"), "w"), indent=1)
    print("conditions:", json.dumps(cond_before), flush=True)

    # Normalize to 60 Hz first
    print(display_cmd("set-refresh 60", wait=3), flush=True)
    time.sleep(10)
    for r in (1, 2, 3):
        rep = run_report("phase5.4_refresh60_run%d_br307_usb_wifi_down_perf" % r)
        json.dump(rep, open(os.path.join(EV, "phase5.4_refresh60_run%d.json" % r), "w"), indent=1)
        sm = rep["summary"]
        print("[60Hz run%d] mW=%s refresh=%s cpu%%=%s irq/s=%s gpu_busy=%s" % (
            r, sm["battery_power_mW"]["mean_discharge_mW"], sm["display_refresh_hz"],
            sm["cpu_util_pct_mean"], sm["interrupts_per_s_mean"], sm["gpu_busy_pct_mean"]), flush=True)
        time.sleep(6)

    # Switch to 120 Hz
    print(display_cmd("set-refresh 120", wait=3), flush=True)
    time.sleep(10)
    for r in (1, 2, 3):
        rep = run_report("phase5.4_refresh120_run%d_br307_usb_wifi_down_perf" % r)
        json.dump(rep, open(os.path.join(EV, "phase5.4_refresh120_run%d.json" % r), "w"), indent=1)
        sm = rep["summary"]
        print("[120Hz run%d] mW=%s refresh=%s cpu%%=%s irq/s=%s gpu_busy=%s" % (
            r, sm["battery_power_mW"]["mean_discharge_mW"], sm["display_refresh_hz"],
            sm["cpu_util_pct_mean"], sm["interrupts_per_s_mean"], sm["gpu_busy_pct_mean"]), flush=True)
        time.sleep(6)

    # Safe blanking: measure screen off while system awake (PowerSaveMode=3)
    print(display_cmd("blank", wait=2), flush=True)
    time.sleep(4)
    for r in (1, 2):
        rep = run_report("phase5.4_blanked_awake_run%d_br307_perf_usb_wifi_down" % r)
        json.dump(rep, open(os.path.join(EV, "phase5.4_blanked_run%d.json" % r), "w"), indent=1)
        sm = rep["summary"]
        print("[blank run%d] mW=%s refresh=%s cpu%%=%s irq/s=%s gpu_busy=%s display=%s" % (
            r, sm["battery_power_mW"]["mean_discharge_mW"], sm["display_refresh_hz"],
            sm["cpu_util_pct_mean"], sm["interrupts_per_s_mean"], sm["gpu_busy_pct_mean"],
            json.dumps(rep["intervals"][0]["display"])), flush=True)
        time.sleep(4)
    print(display_cmd("unblank", wait=2), flush=True)
    time.sleep(3)

    # Repeated blank/unblank cycles + verification
    cycles = []
    for i in range(5):
        out1 = display_cmd("blank", wait=1)
        out2 = display_cmd("unblank", wait=1)
        cycles.append({"cycle": i+1, "blank": out1, "unblank": out2})
    s = DRUN_PRELUDE + 'drun status\n' + 'echo "gnome_shell_pid=$(pgrep -x gnome-shell | tr "\\n" " ")"\n' + \
        'echo "gpu_reset_count=$(cat /sys/class/kgsl/kgsl-3d0/reset_count)"\n' + \
        'echo "failed_units=$(systemctl --failed --no-legend | wc -l)"\n' + \
        'echo "systemd=$(systemctl is-system-running)"\n'
    final = yr.run_script(s, timeout=20)
    with open(os.path.join(EV, "phase5.4_blank_cycles.txt"), "w") as f:
        for c in cycles:
            f.write("=== cycle %d ===\n%s--- unblank ---\n%s" % (c["cycle"], c["blank"], c["unblank"]))
        f.write("=== final ===\n" + final)
    print("cycles done; final tail:", final[-400:], flush=True)

    cond_after = conditions()
    json.dump(cond_after, open(os.path.join(EV, "phase5.4_conditions_after.json"), "w"), indent=1)
    print("conditions after:", json.dumps(cond_after), flush=True)

if __name__ == "__main__":
    main()
