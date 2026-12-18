#!/bin/sh
# Checkpoint 5.6 CDSP dependency / firmware / sync_state probe (read-only first).
set -u
echo "=== remoteproc states ==="
for r in /sys/class/remoteproc/remoteproc*; do
    echo "$r name=$(cat $r/name) state=$(cat $r/state) fw=$(cat $r/firmware 2>/dev/null)"
done
echo "=== cdsp platform device binding ==="
D=/sys/bus/platform/devices/32300000.remoteproc-cdsp
ls -la "$D/driver" 2>&1
ls -la "$D" | head -30
echo "=== firmware files ==="
ls -l /vendor/firmware_mnt/image/cdsp* /vendor/firmware_mnt/image/cdspr* 2>&1 | head -40
echo "=== /lib/firmware cdsp links ==="
ls -l /lib/firmware/cdsp* 2>&1 | head -20
echo "=== dmesg cdsp/sync_state ==="
dmesg | grep -iE 'cdsp|sync_state\(\) pending due to .*(cdsp|adsp)|request_firmware.*cdsp' | tail -60
echo "=== counts of sync_state pending ==="
dmesg | grep -c 'sync_state() pending due to '
dmesg | grep -c 'sync_state() pending due to 32300000.remoteproc-cdsp'
dmesg | grep -c 'sync_state() pending due to 3000000.remoteproc-adsp'
echo "=== cdsp DT node ==="
N=/sys/firmware/devicetree/base/soc/remoteproc-cdsp@32300000
for f in "$N"/*; do [ -f "$f" ] || continue; printf '%s: ' "$(basename "$f")"; tr '\0' ' ' < "$f" | head -c 200; echo; done
echo "=== interconnect cdsp votes ==="
grep -iE 'cdsp|remoteproc' /sys/kernel/debug/interconnect/interconnect_summary | head -40
echo "=== regulators cdsp / mx,cx ==="
grep -iE 'cdsp|lcxlvl|cxlvl|mxclvl|nsp' /sys/kernel/debug/regulator/regulator_summary | head -60
