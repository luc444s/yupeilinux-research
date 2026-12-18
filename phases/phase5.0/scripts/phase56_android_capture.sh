#!/bin/bash
# Read-only stock Android/HyperOS comparison capture over ADB (no partition writes).
set -u
OUT=${1:-evidence/phase5.6_android_live_probe.txt}
SERIAL=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1; exit}')
if [ -z "${SERIAL:-}" ]; then echo "no adb device"; adb devices; exit 1; fi
echo "ADB serial=$SERIAL"
{
  echo "=== timestamp/host ==="; date -u +%FT%TZ
  echo "=== identity ==="
  adb -s "$SERIAL" shell 'getprop ro.product.device; getprop ro.build.version.release; getprop ro.build.version.incremental; getprop ro.build.fingerprint; getprop ro.boot.slot_suffix; getprop ro.boot.verifiedbootstate; uname -a; cat /proc/uptime' 2>&1
  echo "=== root availability ==="
  adb -s "$SERIAL" shell 'id; which su 2>/dev/null || true; (su -c id) 2>&1 | head -3' 2>&1
  echo "=== dumpsys battery ==="
  adb -s "$SERIAL" shell dumpsys battery 2>&1
  echo "=== power_supply battery sysfs ==="
  adb -s "$SERIAL" shell 'for f in /sys/class/power_supply/battery/{status,voltage_now,current_now,capacity,temp,charge_counter,time_to_empty_now}; do echo "$f=$(cat $f 2>&1)"; done' 2>&1
  echo "=== dumpsys power ==="
  adb -s "$SERIAL" shell dumpsys power 2>&1 | grep -iE 'mWakefulness|mLastSleepTime|mLastWakeTime|mLastSleepReason|mUseAutoSuspend|mHalAutoSuspend|mHolding|mWakeLockSummary|mIsPowerSave|mDeviceIdleMode|mLightDeviceIdleMode|mAlwaysOn|mDoze|Display Power|state=|Wake Locks|Suspend Blockers|Battery saving stats|deep|screen|Doze|mScreen' | head -120
  echo "=== dumpsys deviceidle ==="
  adb -s "$SERIAL" shell dumpsys deviceidle 2>&1 | grep -iE 'mState=|mLightState=|mDeepEnabled|mLightEnabled|inactive_to|idle_after|light_after|light_idle|idle_to|mActiveIdleOpCount|mIdlePending' | head -60
  echo "=== dumpsys batterystats ==="
  adb -s "$SERIAL" shell dumpsys batterystats 2>&1 | grep -iE 'Time on battery|Screen off|Screen on|Deep sleep|Device idle|Discharge step|Estimated battery capacity|Min learned|Max learned|Last learned|Battery time remaining|mAh|Uptime|Awake|Screen doze' | head -100
  echo "=== display ==="
  adb -s "$SERIAL" shell 'settings get system screen_brightness; settings get system screen_off_timeout; wm density; wm size; dumpsys display | grep -iE "mScreenState|mBrightness|mActiveMode|mBaseDisplayInfo|DisplayDeviceInfo|refresh|fps" | head -40; dumpsys SurfaceFlinger | grep -iE "refresh|fps|Display" | head -30' 2>&1
  echo "=== wifi ==="
  adb -s "$SERIAL" shell 'settings get global wifi_on; ip -br addr 2>&1; dumpsys wifi | grep -iE "Wi-Fi is|mWifiInfo|SSID|RSSI|Link speed|frequency|screen|power save|state:" | head -50; dumpsys netstats | head -5' 2>&1 | head -100
  echo "=== bluetooth ==="
  adb -s "$SERIAL" shell 'settings get global bluetooth_on; dumpsys bluetooth_manager | grep -iE "enabled|state|Connected|bonded|device|Name|address" | head -60' 2>&1 | head -80
  echo "=== cpu idle/freq/walt/lpm (may be restricted) ==="
  adb -s "$SERIAL" shell 'cat /sys/devices/system/cpu/cpuidle/current_driver /sys/devices/system/cpu/cpuidle/current_governor /sys/devices/system/cpu/cpuidle/available_governors 2>&1; for p in /sys/devices/system/cpu/cpufreq/policy*; do echo "$p gov=$(cat $p/scaling_governor 2>&1) cur=$(cat $p/scaling_cur_freq 2>&1) min=$(cat $p/scaling_min_freq 2>&1) max=$(cat $p/scaling_max_freq 2>&1)"; done; echo mem_sleep=$(cat /sys/power/mem_sleep 2>&1); echo state=$(cat /sys/power/state 2>&1); echo sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>&1); echo prediction_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled 2>&1); for c in /sys/devices/system/cpu/cpu0/cpuidle/state*; do echo "$c name=$(cat $c/name 2>&1) disable=$(cat $c/disable 2>&1) usage=$(cat $c/usage 2>&1) time=$(cat $c/time 2>&1)"; done' 2>&1 | head -120
  echo "=== cpu/irq/wakeup/thermal/remoteproc ==="
  adb -s "$SERIAL" shell 'head -3 /proc/interrupts 2>&1; cat /proc/loadavg 2>&1; for r in /sys/class/remoteproc/remoteproc*; do echo "$r $(cat $r/name 2>&1) $(cat $r/state 2>&1)"; done; dumpsys thermalservice 2>&1 | grep -iE "Thermal Status|Temperature|battery|CPU|GPU|skin" | head -40; cat /sys/class/thermal/thermal_zone0/type /sys/class/thermal/thermal_zone0/temp 2>&1' 2>&1 | head -100
  echo "=== qcom_stats / adsp_sleepmon / cpuss debugfs (may be restricted) ==="
  adb -s "$SERIAL" shell 'ls -la /sys/kernel/debug/qcom_stats /sys/kernel/debug/adspsleepmon /sys/kernel/debug/qcom_cpuss_sleep_stats 2>&1 | head -40; for f in /sys/kernel/debug/qcom_stats/{apss,adsp,wpss,cdsp,ddr}; do echo "--- $f"; cat $f 2>&1; done' 2>&1 | head -80
  echo "=== modules relevant ==="
  adb -s "$SERIAL" shell 'cat /proc/modules 2>&1 | grep -E "qcom_lpm|qcom_stats|cpuss_sleep|adsp_sleepmon|qca_cld3|sched_walt|kgsl|qcom_q6v5_pas" | head -40' 2>&1
} > "$OUT" 2>&1
echo "wrote $OUT ($(wc -c < "$OUT") bytes)"
