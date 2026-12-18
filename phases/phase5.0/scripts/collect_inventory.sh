#!/bin/sh
# Phase 5.0 Checkpoint 5.1 - hardware power-management inventory (read-only)
echo "===== IDENTITY ====="
uname -a; cat /proc/cmdline; echo; uptime
cat /sys/firmware/devicetree/base/model 2>/dev/null; echo
cat /proc/version
echo "systemd: $(systemctl is-system-running 2>&1) failed=$(systemctl --failed --no-legend 2>/dev/null | wc -l)"
echo "slot: $(cat /proc/cmdline | grep -o 'slot_suffix=[^ ]*' || true)"
echo

echo "===== CPUIDLE ====="
echo "driver=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null) governor=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null) available=$(cat /sys/devices/system/cpu/cpuidle/available_governors 2>/dev/null)"
for c in /sys/devices/system/cpu/cpu[0-7]; do
  echo "--- $(basename $c)"
  for s in $c/cpuidle/state*; do [ -d "$s" ] || continue
    echo "$(basename $s) name=$(cat $s/name 2>/dev/null) disable=$(cat $s/disable 2>/dev/null) lat=$(cat $s/latency 2>/dev/null) res=$(cat $s/residency 2>/dev/null) usage=$(cat $s/usage 2>/dev/null) time=$(cat $s/time 2>/dev/null) power=$(cat $s/power 2>/dev/null)"
  done
done
echo

echo "===== CPUFREQ ====="
for p in /sys/devices/system/cpu/cpufreq/policy*; do
  echo "--- $(basename $p)"
  echo "affected=$(cat $p/affected_cpus) related=$(cat $p/related_cpus) driver=$(cat $p/scaling_driver) governor=$(cat $p/scaling_governor) avail_gov=$(cat $p/scaling_available_governors)"
  echo "avail_freq=$(cat $p/scaling_available_frequencies)"
  echo "cur=$(cat $p/scaling_cur_freq) cpuinfo=$(cat $p/cpuinfo_cur_freq) min=$(cat $p/scaling_min_freq) max=$(cat $p/scaling_max_freq) max_hw=$(cat $p/cpuinfo_max_freq 2>/dev/null) min_hw=$(cat $p/cpuinfo_min_freq 2>/dev/null)"
  echo "stats=$(cat $p/stats/time_in_state 2>/dev/null | tr '\n' ';')"
done
echo

echo "===== CPU TOPOLOGY / CAPACITY ====="
for c in /sys/devices/system/cpu/cpu[0-7]; do
  echo "$(basename $c) core=$(cat $c/topology/core_id) cluster=$(cat $c/topology/cluster_id) capacity=$(cat $c/cpu_capacity 2>/dev/null) cpuidle_driver=$(cat $c/cpuidle/driver/name 2>/dev/null)"
done
echo

echo "===== QCOM LPM / POWER DOMAINS ====="
find /sys/devices/system/cpu/qcom_lpm -maxdepth 3 2>/dev/null | head -30
for f in /sys/devices/system/cpu/qcom_lpm/parameters/*; do [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null | tr '\n' ' ')"; done
cat /sys/kernel/debug/pm_genpd/pm_genpd_summary 2>/dev/null
echo

echo "===== PSCI / SLEEP / POWER_DEBUG ====="
cat /sys/kernel/debug/psci 2>/dev/null
echo "state=$(cat /sys/power/state 2>/dev/null) mem_sleep=$(cat /sys/power/mem_sleep 2>/dev/null) suspend_stats_file=$(cat /sys/kernel/debug/suspend_stats 2>/dev/null | tr '\n' '|')"
cat /sys/kernel/debug/sleep_time 2>/dev/null
for f in /sys/class/power_debug/*; do [ -f "$f" ] && { echo "--- $(basename $f)"; timeout 2 cat "$f" 2>&1 | head -40; }; done
echo

echo "===== REMOTEPROC ====="
for r in /sys/class/remoteproc/remoteproc*; do echo "$(basename $r) name=$(cat $r/name) state=$(cat $r/state) firmware=$(cat $r/firmware)"; done
echo

echo "===== DEVFREQ ====="
for d in /sys/class/devfreq/*; do
  echo "--- $(basename $d)"
  for f in cur_freq min_freq max_freq governor available_governors available_frequencies; do [ -e "$d/$f" ] && echo "$f=$(tr '\n' ' ' < $d/$f 2>/dev/null | head -c 500)"; done
done
echo

echo "===== KGSL ====="
K=/sys/class/kgsl/kgsl-3d0
for f in gpu_model gpu_busy_percentage gpu_freq gpu_available_frequencies gpu_min_freq gpu_max_freq force_clk_on force_bus_on force_rail_on idle_timer base_pwr thermal_pwrlevel min_pwrlevel max_pwrlevel default_pwrlevel num_pwrlevels reset_count; do [ -e $K/$f ] && echo "$f=$(timeout 1 head -c 300 $K/$f 2>/dev/null | tr '\n' ' ')"; done
echo "power: status=$(cat $K/power/runtime_status 2>/dev/null) control=$(cat $K/power/control 2>/dev/null) usage=$(cat $K/power/runtime_usage 2>/dev/null) active_ms=$(cat $K/power/runtime_active_time 2>/dev/null) suspended_ms=$(cat $K/power/runtime_suspended_time 2>/dev/null)"
find /sys/kernel/debug/kgsl -maxdepth 2 2>/dev/null | head -30
echo

echo "===== DISPLAY / DRM / BACKLIGHT ====="
for c in /sys/class/drm/card0-*; do [ -e "$c/status" ] && echo "$(basename $c) status=$(cat $c/status 2>/dev/null) enabled=$(cat $c/enabled 2>/dev/null) dpms=$(cat $c/dpms 2>/dev/null) modes=$(tr '\n' ' ' < $c/modes 2>/dev/null | head -c 200)"; done
for f in brightness max_brightness bl_power type actual_brightness; do [ -e /sys/class/backlight/panel0-backlight/$f ] && echo "bl_$f=$(cat /sys/class/backlight/panel0-backlight/$f 2>/dev/null)"; done
find /sys/kernel/debug/mi_display -maxdepth 2 2>/dev/null | head -30
echo

echo "===== ENERGY MODEL / WALT / PM_QOS ====="
find /sys/kernel/debug/energy_model -maxdepth 2 2>/dev/null | head -40
echo "--- /proc/sys/walt values ---"
for f in /proc/sys/walt/*; do v=$(timeout 1 cat $f 2>/dev/null | tr '\n' ' '); [ -n "$v" ] && echo "$(basename $f)=$v"; done
echo "--- walt debugfs ---"; find /sys/kernel/debug/walt -maxdepth 2 2>/dev/null | head -40
echo "--- pm_qos paths ---"; find /sys -maxdepth 4 -iname '*pm_qos*' 2>/dev/null | head -20
echo

echo "===== WIFI / BLUETOOTH ====="
echo "--- icnss ---"; find /sys/kernel/debug/icnss -maxdepth 2 2>/dev/null | head -30
echo "--- qca_cld3 ---"; find /sys/kernel/debug/qca_cld3_wcn7750 -maxdepth 2 2>/dev/null | head -30
echo "--- cnss_utils ---"; find /sys/kernel/debug/cnss_utils -maxdepth 2 2>/dev/null | head -20
echo "--- wlan0 ---"; ls /sys/class/net/ 2>/dev/null; iw dev wlan0 link 2>&1 | head -20; cat /sys/class/net/wlan0/operstate 2>/dev/null; echo "wifi_power=$(cat /sys/class/net/wlan0/device/power/runtime_status 2>/dev/null) control=$(cat /sys/class/net/wlan0/device/power/control 2>/dev/null)"
echo "--- bluetooth ---"; ls /sys/class/bluetooth/ 2>/dev/null; rfkill list 2>/dev/null; for t in /sys/class/tty/ttyHS*; do echo "$(basename $t): $(cat $t/device/power/runtime_status 2>/dev/null) control=$(cat $t/device/power/control 2>/dev/null) usage=$(cat $t/device/power/runtime_usage 2>/dev/null)"; done
find /sys/kernel/debug/bluetooth -maxdepth 2 2>/dev/null | head -20
echo

echo "===== STORAGE / USB / PERIPHERALS ====="
echo "--- ufs ---"; ls -d /sys/devices/platform/soc/*ufshc* 2>/dev/null; for p in /sys/devices/platform/soc/*ufshc*/power/runtime_status; do [ -e "$p" ] && echo "$p=$(cat $p)"; done; ls /sys/kernel/debug/ufshcd0 2>/dev/null | head -20
echo "--- usb ---"; for d in /sys/bus/usb/devices/*; do [ -e "$d/power/runtime_status" ] && echo "$(basename $d) idVendor=$(cat $d/idVendor 2>/dev/null) idProduct=$(cat $d/idProduct 2>/dev/null) status=$(cat $d/power/runtime_status 2>/dev/null) control=$(cat $d/power/control 2>/dev/null) wakeup=$(cat $d/power/wakeup 2>/dev/null)"; done
for d in /sys/devices/platform/soc/*ssusb*/power/runtime_status /sys/devices/platform/soc/*dwc3*/power/runtime_status; do [ -e "$d" ] && echo "$d=$(cat $d)"; done
echo "--- touch/keyboard/audio/sensors ---"
for d in $(find /sys/devices -maxdepth 5 \( -iname '*nt36532*' -o -iname '*xiaomi_touch*' -o -iname '*nanosic*' -o -iname '*sound*' -o -iname '*adsp*' -o -iname '*cdsp*' \) 2>/dev/null | head -30); do echo "$d | $(cat $d/uevent 2>/dev/null | head -1) | pm=$(cat $d/power/runtime_status 2>/dev/null) ctl=$(cat $d/power/control 2>/dev/null)"; done
echo "--- dma ---"; ls /sys/class/dma 2>/dev/null | head
echo

echo "===== BATTERY / CHARGER / FUEL GAUGE ====="
ls -la /sys/class/power_supply/ 2>/dev/null
for f in /sys/class/xm_power/fg_master/*; do [ -f "$f" ] && echo "$(basename $f)=$(timeout 1 cat $f 2>/dev/null | tr '\n' ' ')"; done
for f in /sys/class/xm_power/cp_master/*; do [ -f "$f" ] && echo "cp_$(basename $f)=$(timeout 1 cat $f 2>/dev/null | tr '\n' ' ')"; done
echo "charger_debug:"; ls -la /sys/kernel/debug/charger_debug 2>/dev/null; find /sys/kernel/debug/charger_debug -maxdepth 2 2>/dev/null | head -20
echo

echo "===== THERMAL (summary) ====="
for z in /sys/class/thermal/thermal_zone*; do echo "$(basename $z) type=$(cat $z/type 2>/dev/null) temp=$(cat $z/temp 2>/dev/null)"; done | head -60
echo "cooling:"; for c in /sys/class/thermal/cooling_device*; do echo "$(basename $c) type=$(cat $c/type 2>/dev/null) cur=$(cat $c/cur_state 2>/dev/null) max=$(cat $c/max_state 2>/dev/null)"; done | head -60
echo

echo "===== WAKEUP / INTERRUPTS (summary) ====="
echo "wakeup devices: $(ls /sys/class/wakeup 2>/dev/null | wc -l)"
head -40 /sys/kernel/debug/wakeup_sources 2>/dev/null
echo "interrupts lines: $(wc -l < /proc/interrupts)"; head -20 /proc/interrupts
