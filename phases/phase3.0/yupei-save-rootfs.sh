#!/bin/bash
# yupei-save-rootfs.sh: persist the live rootfs back to the USB-NCM host via HTTP PUT.
# Excludes volatile mountpoints; external/host-backed, reversible, no internal writes.
set -e
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
IP=${1:-172.16.42.2}
PORT=${2:-8000}
OUT=/tmp/yupei-rootfs-save.tar.gz
echo "yupei-save-rootfs: packing / (excluding proc sys dev run tmp) ..."
rm -f "$OUT"
tar --numeric-owner --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./run --exclude=./tmp --exclude=./var/cache/apt --exclude=./var/lib/apt/lists -czf "$OUT" -C / .
SIZE=$(stat -c %s "$OUT")
SHA=$(sha256sum "$OUT" | cut -d' ' -f1)
echo "yupei-save-rootfs: uploading $SIZE bytes sha256=$SHA to $IP:$PORT"
exec 3<>/dev/tcp/$IP/$PORT
printf 'PUT /rootfs.tar.gz HTTP/1.0\r\nHost: %s\r\nContent-Length: %s\r\nX-Yupei-Sha256: %s\r\n\r\n' "$IP" "$SIZE" "$SHA" >&3
cat "$OUT" >&3
timeout 15 head -c 300 <&3 || true
exec 3>&-
rm -f "$OUT"
echo "yupei-save-rootfs: done"
