#!/bin/sh
# Phase 5.0 runtime telemetry bootstrap for the Xiaomi Pad 8 (yupei).
# NON-PERSISTENT, REVERSIBLE: runs from the RAM rootfs, writes no partition.
# It boots the stock ADSP firmware (read-only vendor partition) and loads the
# minimal stock Xiaomi battery-gauge module closure so that
# /sys/class/xm_power/fg_master exposes voltage/current/SoC/temp.
# Without this, Phase 4.5's filtered vendor loader leaves battery telemetry
# unavailable (xiaomi_power logs "get battery power supply failed").
set -u
IMG=/vendor/firmware_mnt/image
for f in "$IMG"/adsp.* "$IMG"/adsp_dtb.*; do
    [ -f "$f" ] || continue
    ln -sf "$f" /lib/firmware/"$(basename "$f")"
done
# Load only the minimal battery gauge closure (resolved through modules.dep).
/usr/local/sbin/yupei-modload.sh mca_qcom_battery_gauge 2>&1 | tail -20
# Start ADSP if it is still offline (firmware symlinks above are required).
if [ -e /sys/class/remoteproc/remoteproc0/state ]; then
    st=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)
    [ "$st" = offline ] && { echo start > /sys/class/remoteproc/remoteproc0/state 2>&1 || true; }
fi
# mca_adsp_glink / qcom_battery_gauge retry automatically once ADSP is up.
i=0
while [ $i -lt 20 ]; do
    [ -s /sys/class/xm_power/fg_master/vbatt ] && break
    sleep 0.5
    i=$((i + 1))
done
echo "remoteproc0=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)"
echo "fg_master vbatt=$(cat /sys/class/xm_power/fg_master/vbatt 2>/dev/null) ibatt=$(cat /sys/class/xm_power/fg_master/ibatt 2>/dev/null) rsoc=$(cat /sys/class/xm_power/fg_master/rsoc 2>/dev/null) temp=$(cat /sys/class/xm_power/fg_master/temp 2>/dev/null)"
