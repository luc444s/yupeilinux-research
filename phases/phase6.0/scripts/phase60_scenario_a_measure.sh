#!/bin/sh
# Autonomous, physically-unplugged Phase 5.8 A-D run: 5 independent runs/scenario.
# Requires phase56_device_lib.sh and yupei-power-report staged in /tmp.
# Runtime-only: no partition/rootfs writes, no forced regulators/clocks/PM.
set -eu
. /tmp/phase56_lib.sh
OUTDIR=${OUTDIR_OVERRIDE:-/var/tmp/phase60_scenario_a}
RUN_SECS=${RUN_SECS_OVERRIDE:-300}
INTERVAL=${INTERVAL_OVERRIDE:-10}
SETTLE=${SETTLE_OVERRIDE:-120}
RUNS=${RUNS:-5}
WAIT_UNPLUG=${WAIT_UNPLUG:-600}
SCENARIOS=${SCENARIOS:-A}
mkdir -p "$OUTDIR"
exec >>"$OUTDIR/run.log" 2>&1

cleanup() {
    trap - EXIT INT TERM
    # Restore display for the user; leave the persistent Phase 6 qcom_lpm state
    # sleep_disabled=0 (it is the profile's normal state). Wi-Fi/BT stay off
    # after Scenario A (no saved NetworkManager profile in this rootfs).
    display_on || true
    log "CLEANUP_COMPLETE display_on sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null) governor=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null)"
}
trap cleanup EXIT INT TERM

usb_pm_state() {
    d=/sys/bus/platform/devices/a600000.dwc3/power
    s=/sys/bus/platform/devices/a600000.ssusb/power
    echo "udc=[$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)] state=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null) carrier=$(cat /sys/class/net/usb0/carrier 2>/dev/null) dwc3_pm=$(cat "$d/runtime_status" 2>/dev/null)/$(cat "$d/control" 2>/dev/null)/$(cat "$d/runtime_usage" 2>/dev/null) ssusb_pm=$(cat "$s/runtime_status" 2>/dev/null)/$(cat "$s/control" 2>/dev/null)/$(cat "$s/runtime_usage" 2>/dev/null)"
}

wifi_link_count() {
    iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true
}

check_display_off() {
    bl=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null || true)
    drm=$(grep -m1 'active=' /sys/kernel/debug/dri/0/state 2>/dev/null | tr -d '[:space:]' || true)
    if [ "$bl" = "0" ] || [ "$drm" != "active=0" ]; then
        log "ABORT_DISPLAY_NOT_OFF bl_power=$bl drm=$drm"
        exit 10
    fi
}

check_wifi_off() {
    st=$(cat /sys/class/net/wlan0/operstate 2>/dev/null || true)
    link=$(wifi_link_count)
    if [ "$st" = "up" ] || [ "$link" != "0" ]; then
        log "ABORT_WIFI_NOT_OFF oper=$st link=$link"
        exit 11
    fi
}

check_wifi_on() {
    link=$(wifi_link_count)
    if [ "$link" != "1" ]; then
        log "ABORT_WIFI_NOT_ASSOCIATED oper=$(cat /sys/class/net/wlan0/operstate 2>/dev/null || true) link=$link"
        exit 12
    fi
}

check_bt_off() {
    hci=0
    [ -e /sys/class/bluetooth/hci0 ] && hci=1
    tty=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null || true)
    if [ "$hci" != "0" ] || [ "$tty" != "suspended" ]; then
        log "ABORT_BT_NOT_OFF hci=$hci ttyhs=$tty"
        exit 13
    fi
}

check_bt_on_hid() {
    hci=0
    [ -e /sys/class/bluetooth/hci0 ] && hci=1
    mouse=$(bluetoothctl info 2>/dev/null | grep -c 'Connected: yes' || true)
    if [ "$hci" != "1" ] || [ "$mouse" != "1" ]; then
        log "ABORT_BT_HID_NOT_CONNECTED hci=$hci mouse_connected=$mouse"
        exit 14
    fi
}

check_scenario() {
    case "$1" in
        A) check_display_off; check_wifi_off; check_bt_off ;;
        B) check_display_off; check_wifi_on;  check_bt_off ;;
        C) check_display_off; check_wifi_off; check_bt_on_hid ;;
        D) check_display_off; check_wifi_on;  check_bt_on_hid ;;
    esac
}

scenario_enabled() {
    case " $SCENARIOS " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

# Preflight: telemetry, ADSP/UCSI, modules, and a saved/associated Wi-Fi before unplug.
[ -x /tmp/bootstrap_telemetry.sh ] || { log "ABORT_MISSING_BOOTSTRAP"; exit 2; }
/tmp/bootstrap_telemetry.sh
test -r /sys/class/xm_power/fg_master/vbatt
test -r /sys/class/xm_power/fg_master/ibatt
test "$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)" = "running"
test -e /sys/class/typec/port0
ucsi_online=$(for p in /sys/class/power_supply/ucsi*; do [ -e "$p/online" ] && cat "$p/online"; done 2>/dev/null | grep -c '^1$' || true)
test "$ucsi_online" -ge 1
if [ "$(wifi_link_count)" != "1" ]; then
    # Phase 6 profile starts with Wi-Fi down and no saved NetworkManager connection.
    # Scenario A requires Wi-Fi OFF; accept already-off Wi-Fi and verify it below.
    wst=$(cat /sys/class/net/wlan0/operstate 2>/dev/null || true)
    wlk=$(wifi_link_count)
    if [ "$wst" = "up" ] || [ "$wlk" != "0" ]; then
        log "ABORT_PREFLIGHT_WIFI_STATE oper=$wst link=$wlk"
        exit 3
    fi
    log "PREFLIGHT_WIFI_ALREADY_OFF oper=$wst link=$wlk"
fi
if scenario_enabled C || scenario_enabled D; then
    mouse=$(bluetoothctl info 2>/dev/null | grep -c 'Connected: yes' || true)
    if [ "$mouse" != "1" ]; then
        log "ABORT_PREFLIGHT_HID_NOT_CONNECTED mouse_connected=$mouse"
        exit 6
    fi
fi
/usr/local/sbin/yupei-modload.sh qcom_stats
/usr/local/sbin/yupei-modload.sh qcom_lpm
echo 0 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled
if [ "$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null)" != "qcom-cpu-lpm" ]; then
    echo qcom-cpu-lpm > /sys/devices/system/cpu/cpuidle/current_governor
fi
test "$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled)" = 0
test "$(cat /sys/devices/system/cpu/cpuidle/current_governor)" = "qcom-cpu-lpm"
test -r /sys/kernel/debug/qcom_stats/apss
log "PREFLIGHT_OK wifi_pre_link=$(wifi_link_count) ucsi_online=$ucsi_online governor=$(cat /sys/devices/system/cpu/cpuidle/current_governor) sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled) prediction_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled)"

display_off
check_display_off
if scenario_enabled A || scenario_enabled B; then
    bt_off
    check_bt_off
else
    # C/D-only: keep the HID link alive while waiting for the unplug so it
    # does not have to reconnect after BT is re-enabled in the measured block.
    bt_on_idle
    check_bt_on_hid
fi
wifi_off
log "READY_UNPLUG wait_timeout=${WAIT_UNPLUG}s (Phase 6 Scenario A: unplug USB cable physically; no blind UDC unbind)"
log "USB_BEFORE_UNPLUG $(usb_pm_state)"
i=0
unplugged=0
while [ "$i" -lt "$WAIT_UNPLUG" ]; do
    st=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null || true)
    car=$(cat /sys/class/net/usb0/carrier 2>/dev/null || true)
    if [ "$st" != "configured" ] && [ "$car" != "1" ]; then
        unplugged=1
        log "UNPLUG_DETECTED after=${i}s $(usb_pm_state)"
        break
    fi
    sleep 1
    i=$((i + 1))
done
if [ "$unplugged" != 1 ]; then
    log "UNPLUG_TIMEOUT no measurement attempted $(usb_pm_state)"
    exit 4
fi
# Let DWC3 DRD release its runtime-PM reference naturally; never force power/control.
j=0
while [ "$j" -lt 20 ]; do
    pm_dwc3=$(cat /sys/bus/platform/devices/a600000.dwc3/power/runtime_status 2>/dev/null || true)
    pm_ssusb=$(cat /sys/bus/platform/devices/a600000.ssusb/power/runtime_status 2>/dev/null || true)
    [ "$pm_dwc3" = "suspended" ] && [ "$pm_ssusb" = "suspended" ] && break
    sleep 1
    j=$((j + 1))
done
log "USB_AFTER_UNPLUG $(usb_pm_state)"
if [ "$pm_dwc3" != "suspended" ] || [ "$pm_ssusb" != "suspended" ]; then
    log "USB_RUNTIME_PM_NOT_SUSPENDED aborting before measurement"
    exit 5
fi

run_five() {
    base=$1; sc=$2; r=1
    while [ "$r" -le "$RUNS" ]; do
        check_scenario "$sc"
        log "RUN_BEGIN ${base}_run${r} scenario=$sc usb=$(usb_pm_state)"
        report_run "phase60_${base}_run${r}"
        log "RUN_END ${base}_run${r}"
        sleep 10
        r=$((r + 1))
    done
}

if scenario_enabled A; then
    log "SCENARIO A begin"
    display_off; wifi_off; bt_off; check_scenario A; conditions A_before; sleep "$SETTLE"; run_five A_lpm_usb_off A; conditions A_after; log "SCENARIO A done"
fi
if scenario_enabled B; then
    log "SCENARIO B begin"
    display_off; wifi_on;  bt_off; check_scenario B; conditions B_before; sleep "$SETTLE"; run_five B_lpm_usb_off B; conditions B_after; log "SCENARIO B done"
fi
if scenario_enabled C; then
    log "SCENARIO C begin"
    display_off; wifi_off; bt_on_idle; check_scenario C; conditions C_before; sleep "$SETTLE"; run_five C_lpm_usb_off C; conditions C_after; log "SCENARIO C done"
fi
if scenario_enabled D; then
    log "SCENARIO D begin"
    display_off; wifi_on;  bt_on_idle; check_scenario D; conditions D_before; sleep "$SETTLE"; run_five D_lpm_usb_off D; conditions D_after; log "SCENARIO D done"
fi
log "PHASE60_SCENARIO_A_COMPLETE scenarios=$SCENARIOS reconnect USB and collect $OUTDIR"
