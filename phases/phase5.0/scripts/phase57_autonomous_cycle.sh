#!/bin/sh
# One guarded, autonomous suspend cycle. Intended to be launched before USB unplug.
set -eu
. /tmp/phase56_lib.sh

MODE=${MODE:-freeze}       # freeze, s2idle, deep
DURATION=${DURATION:-5}
OUTROOT=${OUTROOT:-/var/tmp/phase57}
ARM=${ARM:-0}
[ "$ARM" = 1 ] || { echo "ARM=1 required" >&2; exit 2; }
case "$MODE" in freeze|s2idle|deep) ;; *) exit 2;; esac
case "$DURATION" in *[!0-9]*|'') exit 2;; esac
[ "$DURATION" -ge 5 ] || exit 2

RTC=/sys/class/rtc/rtc0
[ -w "$RTC/wakealarm" ] || { echo "RTC wakealarm unavailable" >&2; exit 3; }
RUN="$OUTROOT/$(date -u +%Y%m%dT%H%M%SZ)-${MODE}-${DURATION}s"
mkdir -p "$RUN"
exec >>"$RUN/cycle.log" 2>&1

cleanup() {
    echo 0 >"$RTC/wakealarm" 2>/dev/null || true
    usb_on || true
    display_on || true
    wifi_on || true
    bt_on_idle || true
    echo "CLEANUP_COMPLETE"
}
trap cleanup EXIT INT TERM

irq_count() { awk '/pm8xxx_rtc_alarm/{s=0; for(i=2;i<=9;i++)s+=$i; print s; exit}' /proc/interrupts; }
snapshot() {
    tag=$1
    date -u +%FT%TZ >"$RUN/time-$tag.txt"
    cat /proc/uptime >>"$RUN/time-$tag.txt"
    cat /sys/power/mem_sleep >"$RUN/mem_sleep-$tag.txt"
    find /sys/power/suspend_stats -maxdepth 1 -type f -print -exec cat {} \; >"$RUN/suspend_stats-$tag.txt"
    cat /sys/kernel/debug/wakeup_sources >"$RUN/wakeup_sources-$tag.txt" 2>&1 || true
    mkdir -p "$RUN/qcom_stats-$tag"
    for f in apss adsp adsp_island modem wpss cdsp aosd cxsd ddr; do
        [ -r "/sys/kernel/debug/qcom_stats/$f" ] && timeout 2 cat "/sys/kernel/debug/qcom_stats/$f" >"$RUN/qcom_stats-$tag/$f" 2>&1 || true
    done
    cat /sys/class/xm_power/fg_master/{vbatt,ibatt,temp,rsoc} >"$RUN/battery-$tag.txt" 2>&1 || true
    dmesg >"$RUN/dmesg-$tag.txt"
    for r in /sys/class/remoteproc/remoteproc*; do echo "$r $(cat "$r/name") $(cat "$r/state")"; done >"$RUN/remoteproc-$tag.txt"
}

echo "START mode=$MODE duration=$DURATION"
/usr/local/sbin/yupei-modload.sh qcom_stats || true
display_off
bt_off
wifi_off

echo "READY_UNPLUG fixed_countdown=45 (UDC/carrier are not reliable physical-presence indicators on this kernel)"
sleep 45
echo "USB_STATE_AFTER_COUNTDOWN udc=$(cat /sys/class/udc/a600000.dwc3/state 2>/dev/null || true) carrier=$(cat /sys/class/net/usb0/carrier 2>/dev/null || true)"
usb_off
echo "USB_GADGET_UNBOUND udc=[$(cat /sys/kernel/config/usb_gadget/g1/UDC 2>/dev/null || true)]"

timeout 5 cat /sys/power/wakeup_count >"$RUN/wakeup_count-before.txt" 2>"$RUN/wakeup_count-before.err" || echo $? >"$RUN/wakeup_count-before.rc"
snapshot before
irq_before=$(irq_count)
rtc_before=$(cat "$RTC/since_epoch")
echo 0 >"$RTC/wakealarm"
echo "+$DURATION" >"$RTC/wakealarm"
echo "armed=$(cat "$RTC/wakealarm") irq_before=$irq_before rtc_before=$rtc_before"
sync

set +e
case "$MODE" in
  freeze) echo freeze > /sys/power/state ; suspend_rc=$? ;;
  s2idle) echo s2idle > /sys/power/mem_sleep && echo mem > /sys/power/state; suspend_rc=$? ;;
  deep) echo deep > /sys/power/mem_sleep && echo mem > /sys/power/state; suspend_rc=$? ;;
esac
set -e

rtc_after=$(cat "$RTC/since_epoch")
irq_after=$(irq_count)
echo 0 >"$RTC/wakealarm" || true
echo "RETURNED suspend_rc=$suspend_rc rtc_after=$rtc_after elapsed=$((rtc_after-rtc_before)) irq_after=$irq_after irq_delta=$((irq_after-irq_before))"
snapshot after
systemctl is-system-running >"$RUN/systemd.txt" 2>&1 || true
systemctl --failed --no-legend >>"$RUN/systemd.txt" 2>&1 || true
display_on
wifi_on
bt_on_idle
echo "COMPLETE reconnect USB; evidence=$RUN"
exit "$suspend_rc"
