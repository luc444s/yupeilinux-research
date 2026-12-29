# Phase 7.0 measurement helper (derived from validated Phase 5 device lib)
#!/bin/sh
# Checkpoint 5.6 device-side state control and measurement helpers.
# Runs on the Xiaomi Pad 8 (yupei) as root; all state changes are runtime-only.
set -u

RUN_SECS=${RUN_SECS:-60}
INTERVAL=${INTERVAL:-5}
SETTLE=${SETTLE:-60}
OUTDIR=${OUTDIR:-/tmp/phase56}
REPORT=/tmp/yupei-power-report

log() { echo "[$(date -u +%H:%M:%S)] $*"; }

get_bus() {
    gpid=$(pgrep -x gnome-shell | head -1)
    tr '\0' '\n' < "/proc/$gpid/environ" | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p'
}
drun() {
    bus=$(get_bus)
    runuser -u yupei -- env DBUS_SESSION_BUS_ADDRESS="$bus" XDG_RUNTIME_DIR=/run/user/1000 python3 /tmp/yupei-display.py "$@"
}

display_off() {
    drun blank >/dev/null 2>&1 || true
    sleep 2
    log "display_off bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null) drm=$(grep -m1 'active=' /sys/kernel/debug/dri/0/state 2>/dev/null | tr -d ' ')"
}
display_on() {
    drun unblank >/dev/null 2>&1 || true
    sleep 2
    log "display_on bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null) drm=$(grep -m1 'active=' /sys/kernel/debug/dri/0/state 2>/dev/null | tr -d ' ')"
}

wifi_off() {
    nmcli radio wifi off >/dev/null 2>&1 || true
    i=0
    while [ $i -lt 20 ]; do
        st=$(cat /sys/class/net/wlan0/operstate 2>/dev/null)
        link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true)
        [ "$st" != "up" ] && [ "$link" = "0" ] && break
        sleep 1; i=$((i + 1))
    done
    log "wifi_off oper=$(cat /sys/class/net/wlan0/operstate 2>/dev/null) link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true)"
}

wifi_on() {
    nmcli radio wifi on >/dev/null 2>&1 || true
    i=0
    while [ $i -lt 45 ]; do
        link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true)
        [ "$link" = "1" ] && break
        sleep 1; i=$((i + 1))
    done
    sleep 2
    log "wifi_on oper=$(cat /sys/class/net/wlan0/operstate 2>/dev/null) link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true) ps=$(iw dev wlan0 get power_save 2>/dev/null)"
}

bt_off() {
    rfkill block bluetooth >/dev/null 2>&1 || true
    i=0
    while [ $i -lt 25 ]; do
        hci=0
        [ -e /sys/class/bluetooth/hci0 ] && hci=1
        tty=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null)
        [ "$hci" = "0" ] && [ "$tty" = "suspended" ] && break
        sleep 1; i=$((i + 1))
    done
    log "bt_off hci=$([ -e /sys/class/bluetooth/hci0 ] && echo 1 || echo 0) ttyhs=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null)/$(cat /sys/class/tty/ttyHS0/device/power/control 2>/dev/null) rfkill=$(rfkill list bluetooth 2>/dev/null | grep -c 'Soft blocked: yes')"
}

bt_on_idle() {
    rfkill unblock bluetooth >/dev/null 2>&1 || echo 0 > /sys/class/rfkill/rfkill0/soft 2>/dev/null || true
    i=0
    while [ $i -lt 45 ]; do
        [ -e /sys/class/bluetooth/hci0 ] && break
        sleep 1; i=$((i + 1))
    done
    sleep 2
    bluetoothctl power on >/dev/null 2>&1 || true
    mac=$(bluetoothctl devices 2>/dev/null | awk '/Logi M196/{print $2; exit}')
    if [ -n "$mac" ]; then
        n=1
        while [ $n -le 5 ]; do
            c=$(bluetoothctl info 2>/dev/null | grep -c 'Connected: yes' || true)
            [ "$c" = "1" ] && break
            timeout 8 bluetoothctl connect "$mac" >/dev/null 2>&1 || true
            sleep 3
            n=$((n + 1))
        done
    fi
    c=$(bluetoothctl info 2>/dev/null | grep -c 'Connected: yes' || true)
    log "bt_on hci=$([ -e /sys/class/bluetooth/hci0 ] && echo 1 || echo 0) mouse_connected=$c ttyhs=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null)/$(cat /sys/class/tty/ttyHS0/device/power/control 2>/dev/null)"
}

usb_off() {
    # Runtime-only gadget unbind; equivalent to removing the USB data link
    # while keeping the cable/charging path physically attached.
    [ -f /sys/kernel/config/usb_gadget/g1/UDC ] || return 0
    echo "" > /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null || true
    sleep 2
    log "usb_off udc=[$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)] state=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null) pm=$(cat /sys/bus/platform/devices/a600000.ssusb/power/runtime_status 2>/dev/null)"
}

usb_on() {
    [ -f /sys/kernel/config/usb_gadget/g1/UDC ] || return 0
    cur=$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)
    if [ "$cur" != "a600000.dwc3" ]; then
        echo a600000.dwc3 > /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null || true
    fi
    sleep 3
    log "usb_on udc=[$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)] state=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null) pm=$(cat /sys/bus/platform/devices/a600000.ssusb/power/runtime_status 2>/dev/null)"
}

set_gov() {
    g=$1
    for p in /sys/devices/system/cpu/cpufreq/policy0 /sys/devices/system/cpu/cpufreq/policy2 \
             /sys/devices/system/cpu/cpufreq/policy5 /sys/devices/system/cpu/cpufreq/policy7; do
        echo "$g" > "$p/scaling_governor" 2>/dev/null || true
    done
    log "gov=$g readback=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null)/$(cat /sys/devices/system/cpu/cpufreq/policy2/scaling_governor 2>/dev/null)/$(cat /sys/devices/system/cpu/cpufreq/policy5/scaling_governor 2>/dev/null)/$(cat /sys/devices/system/cpu/cpufreq/policy7/scaling_governor 2>/dev/null)"
}

conditions() {
    label=$1
    f="$OUTDIR/conditions_${label}.txt"
    {
        echo "timestamp=$(date -u +%Y-%m-%dT%H:%M:%SZ) uptime=$(cat /proc/uptime)"
        echo "battery_vbatt=$(cat /sys/class/xm_power/fg_master/vbatt 2>/dev/null) ibatt=$(cat /sys/class/xm_power/fg_master/ibatt 2>/dev/null) rsoc=$(cat /sys/class/xm_power/fg_master/rsoc 2>/dev/null) temp=$(cat /sys/class/xm_power/fg_master/temp 2>/dev/null)"
        echo "display bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null) brightness=$(cat /sys/class/backlight/panel0-backlight/brightness 2>/dev/null)"
        echo "drm: $(grep -m1 -A6 'crtc\[0\]: crtc-0' /sys/kernel/debug/dri/0/state 2>/dev/null | tr '\n' '|')"
        echo "wifi: oper=$(cat /sys/class/net/wlan0/operstate 2>/dev/null) link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true) ps=$(iw dev wlan0 get power_save 2>/dev/null)"
        echo "rfkill: $(rfkill list 2>/dev/null | tr '\n' '|')"
        echo "bt: hci=$([ -e /sys/class/bluetooth/hci0 ] && echo 1 || echo 0) mouse=$(bluetoothctl info 2>/dev/null | grep -c 'Connected: yes' || true)"
        echo "ttyHS0: status=$(cat /sys/class/tty/ttyHS0/device/power/runtime_status 2>/dev/null) control=$(cat /sys/class/tty/ttyHS0/device/power/control 2>/dev/null) usage=$(cat /sys/class/tty/ttyHS0/device/power/runtime_usage 2>/dev/null) active_ms=$(cat /sys/class/tty/ttyHS0/device/power/runtime_active_time 2>/dev/null) suspended_ms=$(cat /sys/class/tty/ttyHS0/device/power/runtime_suspended_time 2>/dev/null)"
        echo "usb: udc=[$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null)] state=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null) usb0=$(cat /sys/class/net/usb0/operstate 2>/dev/null) carrier=$(cat /sys/class/net/usb0/carrier 2>/dev/null) dwc3_runtime=$(cat /sys/bus/platform/devices/a600000.dwc3/power/runtime_status 2>/dev/null)/$(cat /sys/bus/platform/devices/a600000.dwc3/power/control 2>/dev/null)/$(cat /sys/bus/platform/devices/a600000.dwc3/power/runtime_usage 2>/dev/null) ssusb_runtime=$(cat /sys/bus/platform/devices/a600000.ssusb/power/runtime_status 2>/dev/null)/$(cat /sys/bus/platform/devices/a600000.ssusb/power/control 2>/dev/null)/$(cat /sys/bus/platform/devices/a600000.ssusb/power/runtime_usage 2>/dev/null)"
        echo "typec: $(ls /sys/class/typec 2>/dev/null | tr '\n' ' ') data_role=$(cat /sys/class/typec/port0/data_role 2>/dev/null) power_supplies=$(for p in /sys/class/power_supply/*; do [ -e "$p" ] && echo "$(basename "$p")=$(cat "$p/online" 2>/dev/null)"; done | tr '\n' ' ')"
        echo "remoteproc adsp=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null) cdsp=$(cat /sys/class/remoteproc/remoteproc1/state 2>/dev/null) wpss=$(cat /sys/class/remoteproc/remoteproc2/state 2>/dev/null)"
        echo "qcom_lpm: sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null) prediction_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled 2>/dev/null) cluster_pd=$(for d in D0 D1 D2; do printf '%s=%s ' "$d" "$(cat /sys/devices/system/cpu/qcom_lpm/cluster-pd/$d/disable 2>/dev/null)"; done)"
        echo "governors=$(for p in 0 2 5 7; do cat /sys/devices/system/cpu/cpufreq/policy$p/scaling_governor 2>/dev/null; done | tr '\n' '/')"
        echo "cpuidle=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null)/$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null)"
        echo "pm_qos_cpu=$(for c in 0 1 2 3 4 5 6 7; do cat /sys/devices/system/cpu/cpu$c/power/pm_qos_resume_latency_us 2>/dev/null; done | tr '\n' '/') usb_pm_qos=$(cat /sys/kernel/debug/a600000.ssusb/pm_qos_latency 2>/dev/null)"
        echo "cnss_runtime_pm:"; cat /sys/kernel/debug/qca_cld3_wcn7750/cnss_runtime_pm 2>/dev/null | head -20
        echo "subsystem_sleep_state:"; cat /sys/class/power_debug/subsystem_sleep_state 2>/dev/null
        echo "failed_units=$(systemctl --failed --no-legend 2>/dev/null | wc -l) systemd=$(systemctl is-system-running 2>/dev/null)"
    } > "$f"
    cat /sys/kernel/debug/interconnect/interconnect_summary > "$OUTDIR/interconnect_${label}.txt" 2>/dev/null || true
    cat /sys/kernel/debug/pm_genpd/pm_genpd_summary > "$OUTDIR/genpd_${label}.txt" 2>/dev/null || true
}

report_run() {
    label=$1
    $REPORT --scenario "$label" --duration "$RUN_SECS" --interval "$INTERVAL" --compact \
        > "$OUTDIR/${label}.json" 2> "$OUTDIR/${label}.err"
    echo "REPORT_DONE $label $(wc -c < "$OUTDIR/${label}.json")"
}

# Three 60 s runs with 5 s gaps; caller handles settle and state transitions.
run_triple() {
    base=$1
    for r in 1 2 3; do
        report_run "${base}_run${r}"
        sleep 5
    done
}

restore_all() {
    usb_on
    wifi_on
    bt_on_idle
    display_on
    set_gov performance
}
