#!/usr/bin/env bash
set -Eeuo pipefail

# Read-only Phase 8.0 audit over the existing YupeiLinux telnet recovery link.
# No remote file is created and no block device is opened for writing.

HOST=${YUPEI_HOST:-172.16.42.1}
PORT=${YUPEI_PORT:-23}
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT=${1:-"evidence/phase8.0-debian-audit-$STAMP"}
mkdir -p "$OUT"

command -v telnet >/dev/null || { echo 'ERROR: telnet client missing' >&2; exit 1; }
ping -c 1 -W 2 "$HOST" >/dev/null || { echo "ERROR: $HOST unreachable" >&2; exit 1; }

remote_capture() {
  local name=$1 command=$2 raw
  raw="$OUT/$name.raw"
  printf '[capture] %s\n' "$name"
  {
    sleep 0.4
    printf "echo __YUPEI_BEGIN__%s; %s; echo __YUPEI_END__%s; exit\n" "$name" "$command" "$name"
    sleep 0.4
  } | timeout 120 telnet "$HOST" "$PORT" >"$raw" 2>&1 || true
  tr -d '\r' <"$raw" | sed -n "/__YUPEI_BEGIN__${name}/,/__YUPEI_END__${name}/p" >"$OUT/$name.txt"
}

cat >"$OUT/MANIFEST.txt" <<EOF
phase=8.0
captured_utc=$STAMP
transport=telnet-recovery-link
target=$HOST:$PORT
mode=read-only
EOF

remote_capture 00_identity 'id; uname -a; cat /etc/os-release; cat /proc/cmdline; cat /proc/1/comm; systemctl is-system-running 2>&1 || true'
remote_capture 01_luns 'for d in /sys/class/block/sd?; do n=${d##*/}; echo ===$n===; cat $d/size; cat $d/queue/logical_block_size; cat $d/queue/physical_block_size; cat $d/device/model 2>/dev/null || true; cat $d/device/vendor 2>/dev/null || true; done'
remote_capture 02_partition_uevents 'for u in /sys/class/block/sd?*/uevent; do d=${u%/uevent}; echo ===$u===; cat $u; printf "START="; cat $d/start; printf "SIZE="; cat $d/size; done'
remote_capture 03_by_name 'ls -la /dev/block/by-name 2>&1; echo ===userdata===; readlink -f /dev/block/by-name/userdata 2>&1'
remote_capture 04_lsblk 'lsblk -b -o NAME,MAJ:MIN,SIZE,TYPE,FSTYPE,FSVER,LABEL,UUID,PARTLABEL,PARTUUID,MOUNTPOINTS'
remote_capture 05_filesystems 'cat /proc/filesystems; echo ===mounts===; cat /proc/mounts; echo ===dm===; for u in /sys/class/block/dm-*/uevent; do echo ---$u; cat $u; done'
remote_capture 06_boot_nodes 'for p in boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b dtbo_a dtbo_b vbmeta_a vbmeta_b recovery_a recovery_b super metadata misc userdata; do if [ -e /dev/block/by-name/$p ]; then printf "%s " $p; readlink -f /dev/block/by-name/$p; fi; done'
remote_capture 07_boot_hashes 'for p in boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b dtbo_a dtbo_b vbmeta_a vbmeta_b recovery_a recovery_b; do [ -e /dev/block/by-name/$p ] && sha256sum /dev/block/by-name/$p; done'
remote_capture 08_kernel_storage_log 'dmesg | grep -iE "ufs|ufshcd|gpt|partition|I/O error|f2fs|ext4|device-mapper" | tail -n 2000'
remote_capture 09_available_tools 'command -v sgdisk gdisk fdisk lsblk blkid lpdump bootctl avbctl getprop 2>/dev/null || true'

(
  cd "$OUT"
  sha256sum -- MANIFEST.txt *.txt *.raw >SHA256SUMS
)
printf 'Read-only Debian audit captured in %s\n' "$OUT"
