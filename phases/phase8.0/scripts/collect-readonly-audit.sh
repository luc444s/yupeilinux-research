#!/usr/bin/env bash
set -Eeuo pipefail

# Phase 8.0 read-only device audit. This script never invokes fastboot and never
# writes to a block device. Output is written only to the host directory below.

ADB=${ADB:-adb}
SERIAL=${ANDROID_SERIAL:-}
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT=${1:-"evidence/phase8.0-audit-$STAMP"}

mkdir -p "$OUT"

if [[ -n "$SERIAL" ]]; then
  ADB_CMD=("$ADB" -s "$SERIAL")
else
  ADB_CMD=("$ADB")
fi

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
capture() {
  local name=$1 command=$2
  printf '[capture] %s\n' "$name"
  "${ADB_CMD[@]}" exec-out su -c "$command" >"$OUT/$name.txt" 2>"$OUT/$name.err" || {
    printf 'command failed (kept evidence): %s\n' "$name" >&2
    return 0
  }
}

command -v "$ADB" >/dev/null || die "adb not found: $ADB"
mapfile -t DEVICES < <("$ADB" devices | awk 'NR>1 && $2=="device" {print $1}')
if [[ -z "$SERIAL" && ${#DEVICES[@]} -ne 1 ]]; then
  die "expected exactly one authorized Android device; found ${#DEVICES[@]}"
fi
"${ADB_CMD[@]}" get-state | grep -qx device || die "Android device is not in device state"
"${ADB_CMD[@]}" shell su -c 'id -u' | tr -d '\r' | grep -qx 0 || die "root through su is required"

cat >"$OUT/MANIFEST.txt" <<EOF
phase=8.0
captured_utc=$STAMP
mode=read-only
host=$(hostname)
adb=$($ADB version | head -n1)
EOF

capture 00_identity 'getprop ro.product.device; getprop ro.product.model; getprop ro.build.version.incremental; getprop ro.boot.slot_suffix; getprop ro.boot.verifiedbootstate; getprop ro.boot.flash.locked; uname -a; cat /proc/cmdline'
capture 01_block_devices 'for d in /sys/class/block/sd?; do [ -e "$d" ] || continue; n=${d##*/}; echo "=== $n ==="; cat "$d/size"; cat "$d/queue/logical_block_size"; cat "$d/queue/physical_block_size"; cat "$d/device/model" 2>/dev/null; cat "$d/device/vendor" 2>/dev/null; done'
capture 02_partitions 'cat /proc/partitions; echo; ls -l /dev/block/by-name; echo; for u in /sys/class/block/sd?*/uevent; do echo "=== $u ==="; cat "$u"; done'
capture 03_userdata_resolution 'readlink -f /dev/block/by-name/userdata; u=$(readlink -f /dev/block/by-name/userdata); [ -n "$u" ] && { ls -l "$u"; cat "/sys/class/block/${u##*/}/uevent"; }'
capture 04_filesystems 'cat /proc/filesystems; echo "=== mounts ==="; cat /proc/mounts; echo "=== dm ==="; for u in /sys/class/block/dm-*/uevent; do echo "--- $u"; cat "$u"; done'
capture 05_fstab 'for f in /vendor/etc/fstab* /odm/etc/fstab* /system/etc/fstab*; do [ -f "$f" ] && { echo "=== $f ==="; cat "$f"; }; done'
capture 06_boot_properties 'getprop | grep -E "\[(ro\.boot\.|ro\.virtual_ab|ro\.build\.ab_update|ro\.build\.version\.incremental|ro\.crypto\.|ro\.product\.)" | sort'
capture 07_bootctl 'command -v bootctl >/dev/null && bootctl hal-info; command -v bootctl >/dev/null && bootctl get-current-slot; command -v bootctl >/dev/null && bootctl is-slot-bootable 0; command -v bootctl >/dev/null && bootctl is-slot-bootable 1; command -v bootctl >/dev/null && bootctl is-slot-marked-successful 0; command -v bootctl >/dev/null && bootctl is-slot-marked-successful 1'
capture 08_dynamic_partitions 'command -v lpdump >/dev/null && lpdump; echo "=== super ==="; readlink -f /dev/block/by-name/super; echo "=== snapshots ==="; ls -la /metadata/ota 2>/dev/null; ls -la /metadata/gsi 2>/dev/null'
capture 09_avb 'getprop | grep -E "\[(ro\.boot\.(avb|vbmeta|verifiedboot|verity)|ro\.build\.version\.security_patch)" | sort; for p in vbmeta_a vbmeta_b vbmeta_system_a vbmeta_system_b vbmeta_vendor_a vbmeta_vendor_b; do [ -e "/dev/block/by-name/$p" ] && ls -l "/dev/block/by-name/$p"; done'
capture 10_boot_partitions 'for p in boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b dtbo_a dtbo_b vbmeta_a vbmeta_b recovery_a recovery_b; do if [ -e "/dev/block/by-name/$p" ]; then printf "%s " "$p"; readlink -f "/dev/block/by-name/$p"; fi; done'
capture 11_partition_hashes 'for p in boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b dtbo_a dtbo_b vbmeta_a vbmeta_b recovery_a recovery_b; do [ -e "/dev/block/by-name/$p" ] && sha256sum "/dev/block/by-name/$p"; done'
capture 12_ufs_health 'for h in /sys/class/scsi_host/host*/device/health_descriptor /sys/kernel/debug/ufshcd*/health_descriptor; do [ -r "$h" ] && { echo "=== $h ==="; cat "$h"; }; done; dmesg | grep -iE "ufs|ufshcd|I/O error|gpt" | tail -n 1000'

(
  cd "$OUT"
  sha256sum -- *.txt *.err 2>/dev/null | grep -v 'SHA256SUMS' >SHA256SUMS
)

printf 'Read-only audit captured in %s\n' "$OUT"
