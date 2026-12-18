#!/usr/bin/env python3
"""Phase 5.0 Checkpoint 5.5 - Wi-Fi associated + BT mouse idle measurements (host)."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
import yupei_remote as yr

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EV = os.path.join(BASE, "evidence")
DURATION = 60
INTERVAL = 5
DRUN = r'''
gpid=$(pgrep -x gnome-shell | head -1)
bus=$(tr '\0' '\n' < /proc/$gpid/environ | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')
drun() { runuser -u yupei -- env DBUS_SESSION_BUS_ADDRESS="$bus" XDG_RUNTIME_DIR=/run/user/1000 python3 /tmp/yupei-display.py "$@"; }
'''

def radio_state():
    s = r'''
echo "wifi_link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to')"
echo "wlan_oper=$(cat /sys/class/net/wlan0/operstate 2>/dev/null)"
echo "iw_ps=$(iw dev wlan0 get power_save 2>/dev/null)"
echo "bt_mouse=$(bluetoothctl devices Connected 2>/dev/null | grep -c 'Logi M196')"
echo "bt_conn=$(bluetoothctl info 2>/dev/null | grep -c 'Connected: yes')"
echo "brightness=$(cat /sys/class/backlight/panel0-backlight/brightness 2>/dev/null) bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null)"
echo "mode=$(grep -m1 '^ *mode:' /sys/kernel/debug/dri/0/state 2>/dev/null)"
echo "gov=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null) cpuidle=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null)"
echo "failed=$(systemctl --failed --no-legend 2>/dev/null | wc -l) systemd=$(systemctl is-system-running 2>/dev/null)"
'''
    out = yr.run_script(s, timeout=15)
    d = {}
    for line in out.replace("root@yupei:/# ", "").splitlines():
        if "=" in line and not line.startswith("drun"):
            k, v = line.split("=", 1)
            k = k.strip()
            if k.replace("_", "").isalnum():
                d[k] = v.strip()
    return d

def report(label):
    s = ("/tmp/yupei-power-report --scenario " + label +
         " --interval %d --duration %d --compact > /tmp/_r.json 2>/tmp/_r.err\n" % (INTERVAL, DURATION) +
         "echo __R__; cat /tmp/_r.json; echo; echo __E__\n")
    out = yr.run_script(s, timeout=85)
    a = out.rfind("__R__"); b = out.rfind("__E__")
    if a < 0 or b < 0:
        raise RuntimeError(out[:1000])
    return json.loads(out[a+5:b].replace("\x00", "").strip())

def main():
    pre = radio_state()
    print("pre:", json.dumps(pre), flush=True)
    json.dump(pre, open(os.path.join(EV, "phase5.5_conditions_screen_on_before.json"), "w"), indent=1)
    for r in (1, 2):
        rep = report("phase5.5_wifi_bt_screen_on_120hz_run%d" % r)
        json.dump(rep, open(os.path.join(EV, "phase5.5_wifi_bt_screen_on_run%d.json" % r), "w"), indent=1)
        sm = rep["summary"]
        print("[screen-on run%d] mW=%s cpu%%=%s irq/s=%s wake/s=%s gpu=%s" % (
            r, sm["battery_power_mW"]["mean_discharge_mW"], sm["cpu_util_pct_mean"],
            sm["interrupts_per_s_mean"], sm["wakeups_per_s_mean"], sm["gpu_busy_pct_mean"]), flush=True)
        time.sleep(6)
    print(yr.run_script(DRUN + "drun blank\nsleep 2\n", timeout=20).replace("root@yupei:/# ", ""), flush=True)
    time.sleep(5)
    mid = radio_state()
    print("blanked state:", json.dumps(mid), flush=True)
    json.dump(mid, open(os.path.join(EV, "phase5.5_conditions_blanked.json"), "w"), indent=1)
    for r in (1, 2):
        rep = report("phase5.5_wifi_bt_blanked_run%d" % r)
        json.dump(rep, open(os.path.join(EV, "phase5.5_wifi_bt_blanked_run%d.json" % r), "w"), indent=1)
        sm = rep["summary"]
        print("[blanked run%d] mW=%s cpu%%=%s irq/s=%s wake/s=%s gpu=%s display=%s" % (
            r, sm["battery_power_mW"]["mean_discharge_mW"], sm["cpu_util_pct_mean"],
            sm["interrupts_per_s_mean"], sm["wakeups_per_s_mean"], sm["gpu_busy_pct_mean"],
            json.dumps(rep["intervals"][-1]["display"])), flush=True)
        print("  radio after run:", json.dumps(radio_state()), flush=True)
        time.sleep(4)
    print(yr.run_script(DRUN + "drun unblank\nsleep 2\n", timeout=20).replace("root@yupei:/# ", ""), flush=True)
    time.sleep(3)
    post = radio_state()
    print("post:", json.dumps(post), flush=True)
    json.dump(post, open(os.path.join(EV, "phase5.5_conditions_after.json"), "w"), indent=1)

if __name__ == "__main__":
    main()
