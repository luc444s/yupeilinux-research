#!/bin/bash
# Host-assisted, read-only logical backup of the live YupeiLinux rootfs.
set -euo pipefail
IP=${1:-172.16.42.2}
PORT=${2:-8001}
OUT=/run/rootfs-backup.tar.gz
rm -f "$OUT"
tar --numeric-owner --warning=no-file-changed \
  --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./run \
  --exclude=./tmp --exclude=./var/cache/apt --exclude=./var/lib/apt/lists \
  --exclude=./var/log/journal \
  -czf "$OUT" -C / .
SIZE=$(stat -c %s "$OUT")
SHA=$(sha256sum "$OUT" | cut -d' ' -f1)
echo "packed size=$SIZE sha256=$SHA"
exec 3<>/dev/tcp/$IP/$PORT
printf 'PUT /rootfs.tar.gz HTTP/1.0\r\nHost: %s\r\nContent-Length: %s\r\nX-Yupei-Sha256: %s\r\n\r\n' "$IP" "$SIZE" "$SHA" >&3
cat "$OUT" >&3
timeout 15 head -c 300 <&3 || true
exec 3>&-
rm -f "$OUT"
echo "upload done size=$SIZE sha256=$SHA"
