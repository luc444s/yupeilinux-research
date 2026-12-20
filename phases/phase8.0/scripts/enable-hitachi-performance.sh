#!/usr/bin/env bash
set -Eeuo pipefail

[[ $EUID -eq 0 ]] || { echo 'Run as root' >&2; exit 1; }
model=$(cat /sys/class/block/sdb/device/model | xargs)
serial=$(lsblk -dn -o SERIAL /dev/sdb | xargs)
source=$(findmnt -no SOURCE /mnt/no-tocar)
[[ $model == 'HITACHI HTS54757' && $serial == 'J2140059CLBXAA' && $source == /dev/sdb1 ]] || {
  printf 'Refusing: unexpected disk identity: model=%q serial=%q source=%q\n' \
    "$model" "$serial" "$source" >&2
  exit 1
}

cat >/etc/tlp.d/98-hitachi-performance.conf <<'EOF'
# Keep both SATA disks out of aggressive APM while Phase 8 artifacts are used.
# Position 1: Kingston SSD (sda); position 2: Hitachi HDD (sdb).
DISK_APM_LEVEL_ON_AC="254 254"
DISK_APM_LEVEL_ON_BAT="254 254"
DISK_SPINDOWN_TIMEOUT_ON_AC="0 0"
DISK_SPINDOWN_TIMEOUT_ON_BAT="0 0"
EOF

# Apply immediately, independently of the current AC/battery TLP profile.
hdparm -B 254 -S 0 /dev/sdb
tlp start
hdparm -B /dev/sdb
