#!/usr/bin/env bash
set -Eeuo pipefail

# Copies only the first and last 1 MiB of every UFS LUN to the host. These
# regions contain the primary/secondary GPT structures with ample margin.
# Remote block devices are opened read-only (dd if=); no remote files created.

DEVICE_HOST=${YUPEI_HOST:-172.16.42.1}
HOST_IP=${YUPEI_RECEIVER_IP:-172.16.42.2}
PORT=${YUPEI_RECEIVER_PORT:-48180}
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT=${1:-"backups/gpt-edges-$STAMP"}
mkdir -p "$OUT"

command -v nc >/dev/null || { echo 'ERROR: host nc missing' >&2; exit 1; }
ping -c1 -W2 "$DEVICE_HOST" >/dev/null || { echo 'ERROR: device unreachable' >&2; exit 1; }

remote() {
  local command=$1
  { sleep 0.3; printf '%s; exit\n' "$command"; sleep 0.3; } |
    timeout 45 telnet "$DEVICE_HOST" 23 >/dev/null 2>&1 || true
}

receive() {
  local lun=$1 edge=$2 output command listener
  output="$OUT/${lun}-${edge}-1MiB.bin"
  if [[ $edge == primary ]]; then
    command="dd if=/dev/$lun bs=4096 count=256 2>/dev/null | busybox nc $HOST_IP $PORT"
  else
    command="n=\$(cat /sys/class/block/$lun/size); skip=\$((n/8-256)); dd if=/dev/$lun bs=4096 skip=\$skip count=256 2>/dev/null | busybox nc $HOST_IP $PORT"
  fi

  timeout 60 nc -l "$PORT" >"$output" &
  listener=$!
  sleep 0.2
  remote "$command"
  wait "$listener" || { echo "ERROR: receive failed for $lun $edge" >&2; exit 1; }
  [[ $(stat -c %s "$output") -eq 1048576 ]] || {
    echo "ERROR: short copy for $lun $edge" >&2
    exit 1
  }
  printf '[saved] %s %s\n' "$lun" "$edge"
}

cat >"$OUT/MANIFEST.txt" <<EOF
phase=8.1
captured_utc=$STAMP
source=$DEVICE_HOST
receiver=$HOST_IP
mode=read-only block-device edge backup
bytes_per_edge=1048576
EOF

for lun in sda sdb sdc sdd sde sdf; do
  receive "$lun" primary
  receive "$lun" secondary
done

(cd "$OUT" && sha256sum -- *.bin MANIFEST.txt >SHA256SUMS)
printf 'GPT edge backups saved in %s\n' "$OUT"
