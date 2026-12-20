#!/usr/bin/env bash
# Phase 8.5 minimal HyperOS userdata restore.
# Default is --dry-run. --apply requires an explicit human approval token.
# This script NEVER flashes boot images, super, GPT, vbmeta, dtbo, or firmware,
# never changes slots and never locks the bootloader.
set -Eeuo pipefail

MODE=dry-run
APPROVAL=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) MODE=dry-run ;;
    --apply) MODE=apply ;;
    --confirm-userdata-wipe=I_APPROVE_WIPE_USERDATA_40G) APPROVAL=I_APPROVE_WIPE_USERDATA_40G ;;
    *) echo "usage: $0 [--dry-run | --apply --confirm-userdata-wipe=I_APPROVE_WIPE_USERDATA_40G]" >&2; exit 64 ;;
  esac
  shift
done

SERIAL=${ANDROID_SERIAL:-33449f2c}
ROM=${YUPEI_ROM:-/mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/yupei_global_images_OS4.0.2.0.XPZMIXM_17.0}
BACKUP=${YUPEI_ROOTFS_BACKUP:-/mnt/no-tocar/yupei-phase8/backups/phase8.5/rootfs-live-20261220T042403Z.tar.gz}
EXPECTED_BACKUP_SHA=67b9758dab275832b73bf70850a89433708fc0c704c6bbe8e7bbe85d36497b8e
EXPECTED_METADATA_SHA=e3203ec421d68dd10d05f7c3d04f0b0ca2db5ca9a2daef036d399502e7e3c694
EXPECTED_MISC_SHA=9f1dcbc35c350d6027f98be0f5c8b43b42ca52b7604459c0c42be3aa88913d47
EXPECTED_USERDATA_BYTES=42949672960   # 40 GiB
EXPECTED_METADATA_BYTES=67108864      # 64 MiB
EXPECTED_LINUX_BYTES=204933672960    # 190.86 GiB

die(){ echo "ABORT: $*" >&2; exit 1; }
check_sha(){
  local file=$1 expected=$2 actual
  [[ -f "$file" ]] || die "missing file: $file"
  actual=$(sha256sum "$file" | awk '{print $1}')
  [[ "$actual" == "$expected" ]] || die "SHA-256 mismatch: $file got $actual expected $expected"
  echo "[ok] sha256 $(basename "$file") $actual"
}
FB=(fastboot -s "$SERIAL")
getvar(){
  local key=$1
  "${FB[@]}" getvar "$key" 2>&1 | tr -d '\r' |
    awk -v k="$key" 'index($0,k":")==1 {sub("^[^:]*:[[:space:]]*",""); print; exit}'
}
getvar_all_value(){
  local key=$1
  "${FB[@]}" getvar all 2>&1 | tr -d '\r' |
    sed -n "s/^(bootloader)[[:space:]]*${key}:[[:space:]]*//p" | head -n 1
}
num(){ python3 -c 'import sys; print(int(sys.argv[1],0))' "$1"; }

[[ $MODE == dry-run || $APPROVAL == I_APPROVE_WIPE_USERDATA_40G ]] ||
  die "--apply requires --confirm-userdata-wipe=I_APPROVE_WIPE_USERDATA_40G"

echo "MODE=$MODE SERIAL=$SERIAL"
echo "ROM=$ROM"
echo "BACKUP=$BACKUP"

check_sha "$ROM/images/metadata.img" "$EXPECTED_METADATA_SHA"
check_sha "$ROM/images/misc.img" "$EXPECTED_MISC_SHA"
check_sha "$BACKUP" "$EXPECTED_BACKUP_SHA"
FASTBOOT=$(command -v fastboot) || die "fastboot not found"
FASTBOOT=$(readlink -f "$FASTBOOT") || die "cannot resolve fastboot path"
[[ -x "$(dirname "$FASTBOOT")/make_f2fs" ]] || die "fastboot make_f2fs generator not found beside $FASTBOOT"
echo "[ok] selected partitions: metadata, userdata, misc ONLY"
echo "[ok] forbidden: GPT, super, boot/init_boot/vendor_boot, dtbo, vbmeta, set_active, oem lock"

echo
echo "Planned writes (no writes occur in dry-run):"
echo "  1. fastboot -s $SERIAL erase metadata"
echo "  2. fastboot -s $SERIAL flash metadata $ROM/images/metadata.img"
echo "  3. fastboot -s $SERIAL --fs-options=casefold,projid format:f2fs:0xA00000000 userdata"
echo "  4. fastboot -s $SERIAL flash misc $ROM/images/misc.img"
echo "  5. verify getvars, then fastboot -s $SERIAL reboot (manual/after approval step)"

if [[ $MODE == dry-run ]]; then
  echo
  echo "DRY_RUN_ONLY: no device commands sent, no writes performed."
  exit 0
fi

# ---- APPLY MODE: guarded preflight and writes ----
mapfile -t DEVS < <("${FB[@]}" devices | awk '$2=="fastboot" {print $1}')
[[ ${#DEVS[@]} -eq 1 && ${DEVS[0]} == "$SERIAL" ]] || die "expected exactly fastboot device $SERIAL, found: ${DEVS[*]:-none}"
product=$(getvar product); slot=$(getvar current-slot); unlocked=$(getvar unlocked)
userspace=$(getvar is-userspace)
[[ "$product" == "yupei" ]] || die "product=$product (expected yupei)"
[[ "$slot" == "b" ]] || die "current-slot=$slot (expected b; this plan does not change slots)"
[[ "$unlocked" == "yes" ]] || die "unlocked=$unlocked (expected yes)"
[[ "$userspace" == "no" || -z "$userspace" ]] || die "device is in userspace fastboot ($userspace); expected bootloader"

check_size(){
  local part=$1 expected=$2 raw bytes
  # Use getvar all: this bootloader prints the individual partition-size query
  # for userdata as 800000000 while getvar all correctly reports 0xA00000000.
  raw=$(getvar_all_value "partition-size:$part")
  [[ -n "$raw" ]] || die "cannot read partition-size:$part from getvar all"
  bytes=$(num "$raw") || die "unparseable size for $part: $raw"
  [[ "$bytes" == "$expected" ]] || die "partition-size:$part=$bytes expected $expected"
  echo "[ok] partition-size:$part=$bytes (from getvar all: $raw)"
}
check_size userdata "$EXPECTED_USERDATA_BYTES"
check_size metadata "$EXPECTED_METADATA_BYTES"
check_size yupeilinux "$EXPECTED_LINUX_BYTES"

echo "[apply] erasing metadata"
"${FB[@]}" erase metadata
echo "[apply] flashing stock metadata"
"${FB[@]}" flash metadata "$ROM/images/metadata.img"
echo "[apply] formatting 40 GiB F2FS userdata (casefold + project quota features)"
"${FB[@]}" --fs-options=casefold,projid format:f2fs:0xA00000000 userdata
echo "[apply] restoring zeroed stock misc (clears BCB)"
"${FB[@]}" flash misc "$ROM/images/misc.img"

echo "[verify] re-reading partition sizes and slot"
check_size userdata "$EXPECTED_USERDATA_BYTES"
check_size metadata "$EXPECTED_METADATA_BYTES"
check_size yupeilinux "$EXPECTED_LINUX_BYTES"
[[ "$(getvar current-slot)" == b ]] || die "slot changed unexpectedly"
echo "APPLY_COMPLETE: metadata/userdata/misc only. Run fastboot -s $SERIAL reboot and validate HyperOS."
