#!/usr/bin/env bash
set -Eeuo pipefail

SOURCE=${1:-/home/lucas/yupei-phase7-work/phase7.2-charger-fast-v1/rootfs-phase7.2-charger-fast-v1.tar.gz}
OUT=${2:-/mnt/no-tocar/yupei-phase8/rootfs-phase8.2-ext4.img}
SIZE=${YUPEI_ROOTFS_SIZE:-8G}
EXPECTED_SOURCE_SHA=97b6dfbe0e348aa2ed42a58579cd7a1acad202ae20ec50162ec43a1f2a3cf731

[[ -f "$SOURCE" ]] || { echo "ERROR: missing rootfs: $SOURCE" >&2; exit 1; }
actual=$(sha256sum "$SOURCE" | awk '{print $1}')
[[ $actual == "$EXPECTED_SOURCE_SHA" ]] || { echo 'ERROR: source SHA mismatch' >&2; exit 1; }
[[ ! -e "$OUT" ]] || { echo "ERROR: refusing to overwrite $OUT" >&2; exit 1; }
command -v fakeroot >/dev/null || { echo 'ERROR: fakeroot missing' >&2; exit 1; }

mkdir -p "$(dirname "$OUT")"
STAGING="$OUT.staging"
[[ ! -e "$STAGING" ]] || { echo "ERROR: refusing to reuse $STAGING" >&2; exit 1; }
mkdir -p "$STAGING"

# Keep extraction and mke2fs in one fakeroot process so stat() observed by
# mke2fs -d contains the numeric UID/GID stored in the rootfs tarball.
fakeroot -- bash -Eeuo pipefail -c '
  source_tar=$1; staging=$2; image=$3; size=$4
  tar --numeric-owner -xzf "$source_tar" -C "$staging"
  truncate -s "$size" "$image"
  mkfs.ext4 -F -L YUPEILINUX_ROOT -d "$staging" "$image"
' _ "$SOURCE" "$STAGING" "$OUT" "$SIZE"

rm -rf -- "$STAGING"

e2fsck -fn "$OUT"
tune2fs -l "$OUT" >"$OUT.tune2fs.txt"
sha256sum "$SOURCE" "$OUT" >"$OUT.SHA256SUMS"
printf 'Created and validated %s\n' "$OUT"
