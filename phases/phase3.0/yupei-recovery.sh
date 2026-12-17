#!/bin/bash
# USB NCM recovery shell service (runs after switch_root to systemd).
# Keeps telnet bound exclusively to usb0 (172.16.42.1:23).
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
BB=/bin/busybox
LOG=/run/yupei-recovery.log
exec >> "$LOG" 2>&1
echo "=== yupei-recovery start $(date -u +%FT%TZ) ==="
kill_by_cmdline() {
    local pat=$1 p pid cmd
    for p in /proc/[0-9]*; do
        [ -r "$p/cmdline" ] || continue
        pid=${p#/proc/}
        [ "$pid" = "$$" ] && continue
        cmd=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
        case "$cmd" in *"$pat"*) kill "$pid" 2>/dev/null ;; esac
    done
}
i=0
while [ ! -e /sys/class/net/usb0 ] && [ $i -lt 100 ]; do i=$((i+1)); sleep 0.1; done
ip link set usb0 up
ip addr replace 172.16.42.1/24 dev usb0
printf 'start 172.16.42.2\nend 172.16.42.2\ninterface usb0\noption subnet 255.255.255.0\n' > /run/udhcpd.conf
: > /run/udhcpd.leases
kill_by_cmdline udhcpd
$BB udhcpd -S /run/udhcpd.conf
kill_by_cmdline telnetd
sleep 0.3
$BB telnetd -b 172.16.42.1 -p 23 -l /bin/bash
sleep 0.7
if ss -ltn 2>/dev/null | grep -q '172.16.42.1:23'; then
    echo "telnet ready on 172.16.42.1:23 (bind usb0 only)"
    ip -br addr show usb0
    # disarm the initramfs auto-reboot watchdog only after recovery is listening
    pkill -f yupei-watchdog 2>/dev/null || true
    echo "watchdog disarmed"
else
    echo "ERROR: telnetd not listening; keeping watchdog armed for auto-reboot"
fi
# upload recovery log to host for diagnostics
if [ -e /sys/class/net/usb0 ]; then
  SZ=$(stat -c %s "$LOG" 2>/dev/null || echo 0)
  { printf 'POST /log HTTP/1.0\r\nContent-Length: %s\r\nX-Yupei-Stage: recovery\r\n\r\n' "$SZ"; cat "$LOG"; } > /dev/tcp/172.16.42.2/8000 2>/dev/null || true
fi
