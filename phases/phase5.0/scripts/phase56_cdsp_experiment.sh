#!/bin/sh
# Checkpoint 5.6 CDSP dependency experiment (runtime-only, reversible).
# Preconditions: display off, Wi-Fi associated, BT idle HID connected,
# USB connected, qcom_stats loaded, governor performance.
set -u
. /tmp/phase56_lib.sh
OUTDIR=${OUTDIR:-/tmp/phase56_cdsp}
mkdir -p "$OUTDIR"
log "CDSP EXPERIMENT START OUTDIR=$OUTDIR RUN_SECS=$RUN_SECS"

cleanup() {
    log "CDSP cleanup: stopping CDSP and removing firmware symlinks"
    if [ "$(cat /sys/class/remoteproc/remoteproc1/state 2>/dev/null)" = "running" ]; then
        echo stop > /sys/class/remoteproc/remoteproc1/state 2>/dev/null || true
        sleep 2
    fi
    rm -f /lib/firmware/cdsp.* /lib/firmware/cdsp_dtb.* /lib/firmware/cdspr.jsn
    log "CDSP cleanup state=$(cat /sys/class/remoteproc/remoteproc1/state 2>/dev/null) links=$(ls /lib/firmware/cdsp* 2>/dev/null | wc -l)"
    restore_all
}
trap cleanup EXIT INT TERM

dump_extra() {
    tag=$1
    {
        echo "=== qcom_stats $tag ==="
        for f in /sys/kernel/debug/qcom_stats/*; do [ -f "$f" ] || continue; echo "--- $f"; cat "$f" 2>&1; done
        echo "=== interconnect cdsp/remoteproc $tag ==="
        grep -iE 'cdsp|remoteproc|llcc_mc|ebi|chm_apps|qnm_aggre' /sys/kernel/debug/interconnect/interconnect_summary | head -120
        echo "=== dmesg cdsp/sync $tag ==="
        dmesg | grep -iE 'cdsp|sync_state|qcom_q6v5_pas.*32|remoteproc1' | tail -80
        echo "=== genpd $tag ==="
        cat /sys/kernel/debug/pm_genpd/pm_genpd_summary 2>/dev/null
    } > "$OUTDIR/extra_${tag}.txt"
}

log "ensure B state (display off, wifi on, bt disabled)"
display_off
bt_off
wifi_on
conditions CDSP_before
dump_extra before
sleep 10
run_triple phase5.6_cdsp_off_baseline

log "linking CDSP firmware and starting remoteproc1"
IMG=/vendor/firmware_mnt/image
for f in "$IMG"/cdsp.* "$IMG"/cdsp_dtb.* "$IMG"/cdspr.jsn; do
    [ -f "$f" ] || continue
    ln -sf "$f" /lib/firmware/"$(basename "$f")"
done
ls -l /lib/firmware/cdsp* | head -30 > "$OUTDIR/firmware_symlinks.txt"
echo start > /sys/class/remoteproc/remoteproc1/state 2>&1 || true
i=0
while [ $i -lt 40 ]; do
    st=$(cat /sys/class/remoteproc/remoteproc1/state 2>/dev/null)
    [ "$st" = "running" ] && break
    sleep 1; i=$((i + 1))
done
log "CDSP start state=$(cat /sys/class/remoteproc/remoteproc1/state 2>/dev/null)"
sleep 20
conditions CDSP_after_start
dump_extra after_start
dmesg | tail -80 > "$OUTDIR/dmesg_after_start.txt"
run_triple phase5.6_cdsp_running
conditions CDSP_after_runs

log "stopping CDSP and removing firmware symlinks"
echo stop > /sys/class/remoteproc/remoteproc1/state 2>/dev/null || true
sleep 3
rm -f /lib/firmware/cdsp.* /lib/firmware/cdsp_dtb.* /lib/firmware/cdspr.jsn
conditions CDSP_after_stop
dump_extra after_stop
sleep 5
report_run phase5.6_cdsp_after_stop_run1
conditions CDSP_end
log "CDSP EXPERIMENT COMPLETE"
