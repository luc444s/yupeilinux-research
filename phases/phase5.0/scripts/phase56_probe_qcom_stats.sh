#!/bin/sh
# Read-only qcom_stats (RPMh stats v4) telemetry probe for Checkpoint 5.6.
set -u
echo "=== before ==="
grep -E 'qcom_stats' /proc/modules || echo "qcom_stats not loaded"
ls -l /sys/kernel/debug/qcom_stats 2>&1 | head -5
for f in /sys/class/power_debug/cxvt_state /sys/class/power_debug/ddrvt_state /sys/class/power_debug/llcvt_state /sys/class/power_debug/subsystem_sleep_state; do
    echo "--- $f before"; cat "$f" 2>&1 | head -40
done
echo "=== load qcom_stats ==="
/usr/local/sbin/yupei-modload.sh qcom_stats 2>&1 | tail -30
sleep 2
grep -E 'qcom_stats' /proc/modules || echo "qcom_stats not loaded after"
echo "=== dmesg ==="
dmesg | grep -iE 'qcom_stats|stats|rpmh-stats|sram@c3f|Failed to create' | tail -40
echo "=== debugfs tree ==="
find /sys/kernel/debug/qcom_stats -maxdepth 3 -printf '%y %p\n' 2>/dev/null | sort
for f in $(find /sys/kernel/debug/qcom_stats -maxdepth 2 -type f 2>/dev/null | sort); do
    echo "=== $f ==="
    cat "$f" 2>&1 | head -120
done
echo "=== power_debug after ==="
for f in /sys/class/power_debug/cxvt_state /sys/class/power_debug/ddrvt_state /sys/class/power_debug/llcvt_state /sys/class/power_debug/subsystem_sleep_state; do
    echo "--- $f after"; cat "$f" 2>&1 | head -80
done
echo "=== unload qcom_stats ==="
rmmod qcom_stats 2>&1 || echo "rmmod failed"
sleep 1
grep -E 'qcom_stats' /proc/modules || echo "unloaded"
echo "=== after unload ==="
ls -l /sys/kernel/debug/qcom_stats 2>&1 | head -3
