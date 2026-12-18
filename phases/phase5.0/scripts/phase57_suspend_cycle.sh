#!/bin/sh
# Guarded autonomous suspend test. Refuses to run without a working RTC wakealarm.
set -eu

MODE=${MODE:-freeze}
SECONDS=${SECONDS:-5}
OUT=${OUT:-/var/tmp/phase5.7-suspend-cycle}
ARM=${ARM:-0}

[ "$ARM" = 1 ] || { echo "Refusing: set ARM=1 after recovery checks" >&2; exit 2; }
case "$MODE" in freeze|mem) ;; *) echo "Unsupported MODE=$MODE" >&2; exit 2;; esac
case "$SECONDS" in *[!0-9]*|'') exit 2;; esac
[ "$SECONDS" -ge 5 ] || exit 2

RTC=$(find -L /sys/class/rtc -maxdepth 3 -name wakealarm -print -quit)
[ -n "$RTC" ] && [ -w "$RTC" ] || {
    echo "Refusing: no writable RTC wakealarm; do not rely on USB/network" >&2
    exit 3
}

mkdir -p "$OUT"
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOG="$OUT/$STAMP-$MODE-${SECONDS}s.txt"
exec >>"$LOG" 2>&1
echo "START $(date -u +%FT%TZ) uptime=$(cat /proc/uptime)"
cat /sys/power/state /sys/power/mem_sleep
find /sys/power/suspend_stats -maxdepth 1 -type f -print -exec cat {} \;
dmesg >"$OUT/$STAMP-dmesg-before.txt"
sync
echo 0 >"$RTC"
echo "+$SECONDS" >"$RTC"
echo "$MODE" > /sys/power/state
echo 0 >"$RTC" || true
echo "RESUMED $(date -u +%FT%TZ) uptime=$(cat /proc/uptime)"
find /sys/power/suspend_stats -maxdepth 1 -type f -print -exec cat {} \;
dmesg >"$OUT/$STAMP-dmesg-after.txt"
systemctl is-system-running
systemctl --failed --no-legend
