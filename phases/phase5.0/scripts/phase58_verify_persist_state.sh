#!/bin/sh
# Read-only verification of the persistent Phase 5.8 qcom_lpm profile.
# Run on the device over the USB-NCM telnet shell; prints key=value evidence.
echo "=== identity"
echo "device_utc=$(date -u +%FT%TZ)"
echo "uptime=$(cat /proc/uptime)"
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
uname -a
echo "=== profile files"
cat /etc/yupei-profile 2>&1 || true
sha256sum /etc/yupei-profile /usr/local/sbin/yupei-qcom-lpm-enable.sh /etc/systemd/system/yupei-qcom-lpm.service 2>&1 || true
ls -l /etc/yupei-profile /usr/local/sbin/yupei-qcom-lpm-enable.sh /etc/systemd/system/yupei-qcom-lpm.service /etc/systemd/system/multi-user.target.wants/yupei-qcom-lpm.service 2>&1 || true
echo "=== modules"
grep -E '^(qcom_lpm|qcom_stats|sched_walt|qcom_pdc|qcom_rpmh) ' /proc/modules 2>&1 || true
echo "=== lpm and cpuidle"
echo "sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || echo absent)"
echo "prediction_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled 2>/dev/null || echo absent)"
echo "current_driver=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null || echo absent)"
echo "current_governor=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || echo absent)"
echo "available_governors=$(cat /sys/devices/system/cpu/cpuidle/available_governors 2>/dev/null || echo absent)"
echo "cluster_pd_disable=$(for d in D0 D1 D2; do printf '%s=%s ' "$d" "$(cat "/sys/devices/system/cpu/qcom_lpm/cluster-pd/$d/disable" 2>/dev/null || echo absent)"; done)"
echo "=== systemd"
echo "systemd_state=$(systemctl is-system-running 2>&1 || true)"
echo "failed_units=$(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l)"
systemctl --failed --no-legend --no-pager 2>&1 || true
echo "service_enabled=$(systemctl is-enabled yupei-qcom-lpm.service 2>&1 || true)"
echo "service_active=$(systemctl is-active yupei-qcom-lpm.service 2>&1 || true)"
systemctl status yupei-qcom-lpm.service --no-pager -l 2>&1 | head -30
journalctl -b -u yupei-qcom-lpm.service --no-pager -l 2>&1 | tail -30
echo "=== display/net/health"
echo "bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null || echo absent) drm=$(grep -m1 'active=' /sys/kernel/debug/dri/0/state 2>/dev/null | tr -d '[:space:]' || echo absent)"
echo "wifi_oper=$(cat /sys/class/net/wlan0/operstate 2>/dev/null || echo absent) link=$(iw dev wlan0 link 2>/dev/null | grep -c '^Connected to' || true)"
echo "bluetooth_hci=$([ -e /sys/class/bluetooth/hci0 ] && echo 1 || echo 0)"
echo "graphical=$(systemctl is-active graphical.target 2>&1 || true) multi_user=$(systemctl is-active multi-user.target 2>&1 || true)"
echo "=== dmesg lpm"
dmesg 2>/dev/null | grep -iE 'qcom_lpm|qcom-cpu-lpm|lpm' | tail -20 || true
