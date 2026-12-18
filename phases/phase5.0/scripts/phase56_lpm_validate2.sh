#!/bin/sh
# Clean validation of menu vs qcom-cpu-lpm sleep_disabled=0 with BT service stopped,
# BT blocked, UART auto/suspended (no attach retry storm).
set -u
. /tmp/phase56_lib.sh
OUTDIR=${OUTDIR:-/tmp/phase56_lpm_validate2}
mkdir -p "$OUTDIR"
log "LPM VALIDATE2 START"
cleanup() {
    echo 1 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || true
    echo menu > /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || true
    display_on
    wifi_on
    set_gov performance
    log "LPM VALIDATE2 END gov=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null) sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null) tty=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null)/$(cat /sys/class/tty/ttyHS0/device/power/control 2>/dev/null)"
}
trap cleanup EXIT INT TERM
systemctl stop yupei-bluetooth >/dev/null 2>&1 || true
pkill -f btattach 2>/dev/null || true
sleep 1
rfkill block bluetooth >/dev/null 2>&1 || true
echo auto > /sys/class/tty/ttyHS0/device/power/control 2>/dev/null || true
sleep 2
display_off
wifi_on
	log "state: ttyHS0=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null)/$(cat /sys/class/tty/ttyHS0/device/power/control 2>/dev/null) hci=$(ls /sys/class/bluetooth 2>/dev/null | wc -l) wifi=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to')"
echo menu > /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || true
echo 1 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || true
sleep 20
conditions LPMVAL2_menu_before
run_triple phase5.6_lpm_validate2_menu
conditions LPMVAL2_menu_after
echo qcom-cpu-lpm > /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || true
echo 0 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || true
sleep 20
log "switched gov=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null) sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null)"
conditions LPMVAL2_lpm0_before
run_triple phase5.6_lpm_validate2_sleep_disabled0
conditions LPMVAL2_lpm0_after
log "LPM VALIDATE2 COMPLETE"
