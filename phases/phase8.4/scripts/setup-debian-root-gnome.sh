#!/bin/bash
# Make the persistent Debian GNOME session run directly as root, with rollback backup.
set -euo pipefail
BK=/root/yupei-session-backup-20261220
mkdir -p "$BK"
cp -a /etc/systemd/system/yupei-gnome-shell.service "$BK/yupei-gnome-shell.service"
cp -a /usr/local/bin/yupei-gnome-shell "$BK/yupei-gnome-shell"
cp -a /etc/pam.d/yupei-desktop "$BK/yupei-desktop"

# Keep PipeWire/Bluetooth user services for UID 1000 available for audio sockets.
loginctl enable-linger yupei

python3 - <<'PY'
p='/usr/local/bin/yupei-gnome-shell'
s=open(p).read()
old='export PULSE_SERVER="unix:/run/user/$(id -u)/pulse/native"'
new=('export PULSE_SERVER="unix:/run/user/1000/pulse/native"\n'
     'export PULSE_COOKIE="/home/yupei/.config/pulse/cookie"')
if old in s:
    s=s.replace(old,new)
elif 'export PULSE_SERVER="unix:/run/user/1000/pulse/native"' not in s:
    raise SystemExit('unexpected PULSE_SERVER line in launcher')
open(p,'w').write(s)
PY
chmod 0755 /usr/local/bin/yupei-gnome-shell

mkdir -p /etc/systemd/system/yupei-gnome-shell.service.d
cat >/etc/systemd/system/yupei-gnome-shell.service.d/10-root-session.conf <<'EOF'
[Service]
User=root
Group=root
Environment=HOME=/root USER=root LOGNAME=root
ExecStopPost=
ExecStopPost=-/bin/sh -c 'pkill -x gnome-shell || true'
EOF

systemctl daemon-reload
systemctl stop yupei-gnome-shell.service 2>/dev/null || true
pkill -u yupei -x gnome-shell 2>/dev/null || true
pkill -u yupei -x gnome-control-c 2>/dev/null || true
systemctl reset-failed yupei-gnome-shell.service 2>/dev/null || true
systemctl start yupei-gnome-shell.service
sleep 5
echo "service=$(systemctl is-active yupei-gnome-shell.service)"
ps -eo pid,user,comm | grep -E 'gnome-shell|gnome-control' | grep -v grep || true
echo "session:"
loginctl list-sessions --no-legend || true
