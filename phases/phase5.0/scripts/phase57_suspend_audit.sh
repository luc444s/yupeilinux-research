#!/bin/sh
# Read-only suspend capability audit for YupeiLinux.
set -u

OUT=${1:-/tmp/phase5.7-suspend-audit.txt}
run() {
    echo "### $*"
    timeout 3 sh -c "$*" 2>&1
    echo "rc=$?"
}

exec >"$OUT" 2>&1
echo "timestamp=$(date -u +%FT%TZ)"
run 'cat /sys/power/state'
run 'cat /sys/power/mem_sleep'
# This read waits while a wakeup source is active; never permit the audit to hang.
run 'cat /sys/power/wakeup_count'
run 'find /sys/power/suspend_stats -maxdepth 1 -type f -print -exec cat {} \;'
run 'cat /sys/kernel/debug/suspend_stats'
run 'head -200 /sys/kernel/debug/wakeup_sources'
run 'find /sys/kernel/debug/qcom_stats -maxdepth 1 -type f -print -exec head -30 {} \;'
run 'find /sys/devices/system/cpu -name pm_qos_resume_latency_us -exec sh -c '\''printf "%s=" "$1"; cat "$1"'\'' sh {} \;'
run 'cat /proc/interrupts'
run 'zcat /proc/config.gz | grep -E "^CONFIG_(SUSPEND|SUSPEND_FREEZER|HIBERNATION|PM_SLEEP|PM_SLEEP_SMP|PM_ADVANCED_DEBUG|PM_DEBUG|ARM_PSCI_FW|PSTORE|PSTORE_RAM|RTC_CLASS|RTC_HCTOSYS)="'
# /sys/class/rtc/rtcN is a symlink; -L is mandatory or this falsely reports no RTC.
run 'find -L /sys/class/rtc -maxdepth 3 -type f \( -name wakealarm -o -name name -o -name wakeup \) -print -exec cat {} \;'
run 'find /sys/fs/pstore -maxdepth 1 -type f -ls'
run 'dmesg | grep -Ei "ramoops|pstore|psci|suspend|wakeup" | tail -150'
run 'systemctl is-system-running; systemctl --failed --no-legend'
run 'for r in /sys/class/remoteproc/remoteproc*; do echo "$r $(cat "$r/name") $(cat "$r/state")"; done'
