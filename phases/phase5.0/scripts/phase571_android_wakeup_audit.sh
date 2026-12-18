#!/bin/bash
# Read-only HyperOS wakeup/RTC audit. Requires ADB and root; writes only host evidence.
set -u
OUT=${1:-evidence/phase5.7.1_hyperos_wakeup_audit.txt}
SERIAL=$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1; exit}')
[ -n "${SERIAL:-}" ] || { echo "no ADB device" >&2; exit 1; }
mkdir -p "$(dirname "$OUT")"

root() {
  local encoded
  encoded=$(printf '%s' "$1" | base64 -w0)
  adb -s "$SERIAL" shell "su -c 'echo $encoded | base64 -d | sh'" 2>&1
}
{
  echo "=== host timestamp / identity ==="; date -u +%FT%TZ
  adb -s "$SERIAL" shell 'getprop ro.build.fingerprint; uname -a; su -c id'
  echo "=== RTC interfaces ==="
  root 'ls -la /sys/class/rtc /dev/rtc* 2>&1; cat /proc/driver/rtc 2>&1; for r in /sys/class/rtc/rtc*; do echo ---$r; find $r -maxdepth 2 -type f -print 2>/dev/null | sort; for f in name since_epoch wakealarm date time hctosys max_user_freq device/power/wakeup; do echo $f=$(cat $r/$f 2>&1); done; done'
  echo "=== wakeup sources ==="; root 'cat /sys/kernel/debug/wakeup_sources 2>&1'
  echo "=== interrupts relevant ==="; root 'grep -iE "rtc|alarm|pon|pwr|power|pdc|aoss|pmic|spmi" /proc/interrupts 2>&1'
  echo "=== suspend stats ==="; root 'cat /sys/kernel/debug/suspend_stats 2>&1; find /sys/power/suspend_stats -maxdepth 1 -type f -print -exec cat {} \; 2>&1'
  echo "=== kernel config ==="; root 'zcat /proc/config.gz 2>/dev/null | grep -E "^CONFIG_(RTC|ALARM_TIMER|PM8|QPNP|SPMI|QCOM_PDC|QCOM_AOSS|SUSPEND|PM_SLEEP)"'
  echo "=== modules/drivers ==="; root 'cat /proc/modules | grep -iE "rtc|pm8|qpnp|spmi|pdc|aoss|alarm|pon"; find /sys/bus/platform/drivers /sys/bus/spmi/drivers -maxdepth 2 -type l 2>/dev/null | grep -iE "rtc|pm8|qpnp|pdc|aoss|pon" | sort'
  echo "=== DT matching nodes/properties ==="; root 'find /sys/firmware/devicetree/base -type f 2>/dev/null | grep -iE "rtc|alarm|pdc|aoss|pon|spmi" | sort | head -1000; grep -RialsE "rtc-pm8|qpnp-rtc|qcom,pm8941-rtc|qcom,pm8xxx-rtc|qcom,pdc|qcom,aoss|wakeup-source" /sys/firmware/devicetree/base 2>/dev/null | head -500'
  echo "=== deferred probes ==="; root 'cat /sys/kernel/debug/devices_deferred 2>&1'
  echo "=== alarmtimer ==="; root 'cat /proc/timer_list 2>/dev/null | grep -i -A8 -B3 alarm | head -300; ls -la /sys/kernel/debug/alarm* 2>&1'
  echo "=== Android SystemSuspend ==="; root 'ps -A -o PID,NAME,ARGS | grep -i suspend; lshal 2>/dev/null | grep -i suspend; service list | grep -i suspend; dumpsys suspend_control 2>&1; dumpsys power | grep -iE "autosuspend|suspend blocker|wakelock|wakefulness" | head -200'
  echo "=== AlarmManager ==="; root 'dumpsys alarm | grep -iE "next wake|wakeup|RTC_WAKEUP|ELAPSED_REALTIME_WAKEUP|alarm clock|pending" | head -400'
  echo "=== AOSS/PDC sysfs/debugfs ==="; root 'find /sys/kernel/debug /sys/devices -maxdepth 5 2>/dev/null | grep -iE "/(aoss|pdc)(/|$)" | head -500'
  echo "=== dmesg relevant ==="; root 'dmesg | grep -iE "rtc|alarmtimer|alarm|pm8|qpnp|spmi|pdc|aoss|pon" | tail -500'
} >"$OUT" 2>&1
echo "wrote $OUT ($(wc -c <"$OUT") bytes)"
