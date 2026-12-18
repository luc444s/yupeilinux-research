#!/bin/sh
# Autonomous, physically-unplugged Phase 5.8 A-D run: 5 independent runs/scenario.
# Requires phase56_device_lib.sh and yupei-power-report staged in /tmp.
set -eu
. /tmp/phase56_lib.sh
OUTDIR=${OUTDIR:-/var/tmp/phase58_lpm_abcd}
RUN_SECS=${RUN_SECS_OVERRIDE:-300}
INTERVAL=${INTERVAL_OVERRIDE:-10}
SETTLE=${SETTLE_OVERRIDE:-120}
RUNS=${RUNS:-5}
mkdir -p "$OUTDIR"

cleanup() {
    echo 1 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || true
    echo menu > /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || true
    restore_all || true
}
trap cleanup EXIT INT TERM

[ -x /tmp/bootstrap_telemetry.sh ] && /tmp/bootstrap_telemetry.sh
test -r /sys/class/xm_power/fg_master/vbatt
test -r /sys/class/xm_power/fg_master/ibatt
/usr/local/sbin/yupei-modload.sh qcom_stats
/usr/local/sbin/yupei-modload.sh qcom_lpm
echo 0 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled
test "$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled)" = 0
test -r /sys/kernel/debug/qcom_stats/apss

display_off
bt_off
wifi_off
log "READY_UNPLUG"
log "fixed 60 s physical-unplug window; UDC/carrier are known stale"
sleep 60
log "post-window udc=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null || true) carrier=$(cat /sys/class/net/usb0/carrier 2>/dev/null || true)"
usb_off
sleep 5

run_five() {
    base=$1; r=1
    while [ "$r" -le "$RUNS" ]; do
        report_run "phase5.8_${base}_run${r}"
        sleep 10
        r=$((r + 1))
    done
}

display_off; wifi_off; bt_off; conditions A_before; sleep "$SETTLE"; run_five A_lpm_usb_off; conditions A_after
display_off; wifi_on;  bt_off; conditions B_before; sleep "$SETTLE"; run_five B_lpm_usb_off; conditions B_after
display_off; wifi_off; bt_on_idle; conditions C_before; sleep "$SETTLE"; run_five C_lpm_usb_off; conditions C_after
display_off; wifi_on;  bt_on_idle; conditions D_before; sleep "$SETTLE"; run_five D_lpm_usb_off; conditions D_after
log "PHASE58_COMPLETE reconnect USB and collect $OUTDIR"
