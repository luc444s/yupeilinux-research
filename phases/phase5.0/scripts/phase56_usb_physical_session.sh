#!/bin/sh
# Checkpoint 5.6 Scenario E with PHYSICAL USB cable disconnect (autonomous device job).
# Sequence C -> D -> A -> B (C/D require the BLE mouse connected before unplug).
set -u
. /tmp/phase56_lib.sh
OUTDIR=${OUTDIR:-/tmp/phase56_usb_phys}
mkdir -p "$OUTDIR"
log "PHYSICAL E SESSION START OUTDIR=$OUTDIR RUN_SECS=$RUN_SECS"

cleanup() {
    log "PHYSICAL E CLEANUP restoring display/radios"
    restore_all
    log "PHYSICAL E DONE mode=physical"
}
trap cleanup EXIT INT TERM

log "prepare C state before unplug (display off, wifi off, bt idle HID)"
display_off
wifi_off
bt_on_idle
log "READY_UNPLUG waiting for USB cable physical disconnect"
i=0
while [ $i -lt 300 ]; do
    st=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null)
    car=$(cat /sys/class/net/usb0/carrier 2>/dev/null)
    if [ "$st" != "configured" ] && [ "$car" != "1" ]; then
        log "UNPLUG_DETECTED udc=$st carrier=$car after ${i}s"
        break
    fi
    sleep 1; i=$((i + 1))
done
sleep 10

log "=== E/C (display off, wifi off, bt idle HID, USB physically disconnected) ==="
conditions E_C_before
sleep "$SETTLE"
run_triple phase5.6_E_C_display_off_wifi_off_bt_on
conditions E_C_after

log "=== E/D (display off, wifi associated, bt idle HID, USB physically disconnected) ==="
display_off
bt_on_idle
wifi_on
conditions E_D_before
sleep "$SETTLE"
run_triple phase5.6_E_D_display_off_wifi_on_bt_on
conditions E_D_after

log "=== E/A (display off, wifi off, bt off, USB physically disconnected) ==="
display_off
bt_off
wifi_off
conditions E_A_before
sleep "$SETTLE"
run_triple phase5.6_E_A_display_off_wifi_off_bt_off
conditions E_A_after

log "=== E/B (display off, wifi associated, bt off, USB physically disconnected) ==="
display_off
bt_off
wifi_on
conditions E_B_before
sleep "$SETTLE"
run_triple phase5.6_E_B_display_off_wifi_on_bt_off
conditions E_B_after
log "ALL PHYSICAL E SCENARIOS COMPLETE"
