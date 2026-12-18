#!/bin/sh
# Checkpoint 5.6 controlled scenario session (runs locally on the device).
# Usage: phase56_device_session.sh usb_on|usb_off
set -u
. /tmp/phase56_lib.sh

MODE=${1:-usb_on}
mkdir -p "$OUTDIR"
log "SESSION START mode=$MODE RUN_SECS=$RUN_SECS INTERVAL=$INTERVAL SETTLE=$SETTLE OUTDIR=$OUTDIR"

cleanup() {
    log "CLEANUP restoring display/radios/USB/governor"
    restore_all
    log "SESSION END mode=$MODE"
}
trap cleanup EXIT INT TERM

scenario_A() {
    log "=== SCENARIO A (display off, wifi disconnected, bt disabled) ==="
    display_off
    bt_off
    wifi_off
    conditions A_before
    sleep "$SETTLE"
    run_triple phase5.6_A_display_off_wifi_off_bt_off
    conditions A_after
}

scenario_B() {
    display_off
    log "=== SCENARIO B (display off, wifi associated, bt disabled) ==="
    bt_off
    wifi_on
    conditions B_before
    sleep "$SETTLE"
    run_triple phase5.6_B_display_off_wifi_on_bt_off
    conditions B_after
}

scenario_C() {
    display_off
    log "=== SCENARIO C (display off, wifi disconnected, bt enabled idle HID) ==="
    wifi_off
    bt_on_idle
    conditions C_before
    sleep "$SETTLE"
    run_triple phase5.6_C_display_off_wifi_off_bt_on
    conditions C_after
}

scenario_D() {
    display_off
    log "=== SCENARIO D (display off, wifi associated, bt enabled idle HID) ==="
    bt_on_idle
    wifi_on
    conditions D_before
    sleep "$SETTLE"
    run_triple phase5.6_D_display_off_wifi_on_bt_on
    conditions D_after
}

scenario_F() {
    display_off
    if [ "${F_BT_MODE:-on}" = "off" ]; then
        log "=== SCENARIO F (display off, wifi associated, bt disabled, governor sweep) ==="
        bt_off
    else
        log "=== SCENARIO F (display off, wifi associated, bt idle HID, governor sweep) ==="
        bt_on_idle
    fi
    wifi_on
    fTag=${F_TAG:-F}
    fPrefix=${SCEN_PREFIX_F:-phase5.6_F_display_off}
    for g in performance schedutil walt; do
        set_gov "$g"
        sleep "${F_SETTLE:-20}"
        conditions "${fTag}_${g}_before"
        run_triple "${fPrefix}_${g}"
        conditions "${fTag}_${g}_after"
    done
    set_gov performance
}

shift || true
if [ "$#" -gt 0 ]; then
    SCENARIOS="$*"
else
    if [ "$MODE" = "usb_off" ]; then
        SCENARIOS="A B C D"
    else
        SCENARIOS="A B C D F"
    fi
fi
[ "$MODE" = "usb_off" ] && usb_off
for s in $SCENARIOS; do
    case "$s" in
        A) scenario_A ;;
        B) scenario_B ;;
        C) scenario_C ;;
        D) scenario_D ;;
        F) scenario_F ;;
        *) log "unknown scenario $s"; exit 2 ;;
    esac
done
log "ALL SCENARIOS COMPLETE mode=$MODE scenarios=[$SCENARIOS]"
