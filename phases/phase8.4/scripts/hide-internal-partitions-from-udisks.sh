#!/bin/bash
# Hide internal Android/UFS partitions from udisks/Nautilus, keeping only sda35 (Debian root).
set -euo pipefail

cat >/etc/udev/rules.d/99-yupei-ignore-internal.rules <<'EOF'
# Hide all internal UFS LUN partitions from udisks2/Nautilus by default.
SUBSYSTEM=="block", KERNEL=="sda[0-9]*", ENV{UDISKS_IGNORE}="1"
SUBSYSTEM=="block", KERNEL=="sdb[0-9]*", ENV{UDISKS_IGNORE}="1"
SUBSYSTEM=="block", KERNEL=="sdc[0-9]*", ENV{UDISKS_IGNORE}="1"
SUBSYSTEM=="block", KERNEL=="sdd[0-9]*", ENV{UDISKS_IGNORE}="1"
SUBSYSTEM=="block", KERNEL=="sde[0-9]*", ENV{UDISKS_IGNORE}="1"
SUBSYSTEM=="block", KERNEL=="sdf[0-9]*", ENV{UDISKS_IGNORE}="1"
# Debian rootfs partition remains visible to udisks/Nautilus.
SUBSYSTEM=="block", KERNEL=="sda35", ENV{UDISKS_IGNORE}="0"
EOF

# Unmount anything udisks auto-mounted under /media/root before reloading udisks.
findmnt -rn -o TARGET | grep '^/media/root/' | while read -r m; do
    umount "$m" && echo "unmounted $m" || echo "WARN busy $m"
done || true

udevadm control --reload-rules
udevadm trigger --subsystem-match=block --action=change
sleep 2
systemctl restart udisks2.service 2>/dev/null || true
sleep 2
echo "android mounts remaining:"
mount | grep '^/dev/sd' | grep -v ' / ' || true
echo "udev flags:"
for d in sda14 sda17 sda29 sda30 sda31 sda32 sda34 sda35 sde10; do
    printf '%s=' "$d"
    udevadm info --query=property "/dev/$d" 2>/dev/null | grep '^UDISKS_IGNORE=' || echo '(unset)'
done
