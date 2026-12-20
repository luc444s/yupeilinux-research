#!/usr/bin/env bash
set -Eeuo pipefail

DEVICE_HOST=${YUPEI_HOST:-172.16.42.1}
HOST_IP=${YUPEI_RECEIVER_IP:-172.16.42.2}
PORT=${YUPEI_RECEIVER_PORT:-48181}
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT=${1:-"backups/critical-partitions-$STAMP"}

# Boot-chain images plus Android metadata and device-specific radio/calibration
# state. Firmware executables are backed up but never modified by this project.
PARTITIONS=(
  boot_a boot_b init_boot_a init_boot_b vendor_boot_a vendor_boot_b
  dtbo_a dtbo_b vbmeta_a vbmeta_b vbmeta_system_a vbmeta_system_b
  recovery_a recovery_b misc metadata devinfo secinfo keystore
  modemst1 modemst2 fsg fsc persist
)

mkdir -p "$OUT"
ping -c1 -W2 "$DEVICE_HOST" >/dev/null || { echo 'ERROR: device unreachable' >&2; exit 1; }

remote() {
  local command=$1
  { sleep 0.3; printf '%s; exit\n' "$command"; sleep 0.3; } |
    timeout 900 telnet "$DEVICE_HOST" 23 >/dev/null 2>&1 || true
}

remote_size() {
  local part=$1
  {
    sleep 0.2
    printf 'd=$(readlink -f /dev/block/by-name/%s); echo __SIZE__; cat /sys/class/block/${d##*/}/size; echo __END__; exit\n' "$part"
    sleep 0.2
  } | timeout 10 telnet "$DEVICE_HOST" 23 2>/dev/null | tr -d '\r' |
    sed -n '/^__SIZE__$/,/^__END__$/p' | grep -E '^[0-9]+$' | head -n1
}

cat >"$OUT/MANIFEST.txt" <<EOF
phase=8.1
captured_utc=$STAMP
source=$DEVICE_HOST
receiver=$HOST_IP
mode=read-only critical partition backup
EOF

for part in "${PARTITIONS[@]}"; do
  output="$OUT/$part.img"
  sectors=$(remote_size "$part")
  [[ $sectors =~ ^[0-9]+$ ]] || { echo "ERROR: cannot read size: $part" >&2; exit 1; }
  expected=$((sectors * 512))
  if [[ -e "$output" ]]; then
    offset=$(stat -c %s "$output")
    (( offset <= expected )) || { echo "ERROR: oversized existing file: $output" >&2; exit 1; }
    [[ $((offset % 4096)) -eq 0 ]] || { echo "ERROR: unaligned partial file: $output" >&2; exit 1; }
    printf '[resume] %-17s %12s / %s bytes\n' "$part" "$offset" "$expected"
  else
    : >"$output"
    offset=0
  fi
  while (( offset < expected )); do
    remaining=$((expected - offset))
    # Keep each stream below the recovery Telnet cutoff. Every chunk is
    # independently size-checked and interrupted runs are safely resumable.
    count=$((remaining < 4194304 ? remaining : 4194304))
    [[ $((offset % 4096)) -eq 0 && $((count % 4096)) -eq 0 ]] || {
      echo "ERROR: non-4KiB-aligned partition geometry: $part" >&2; exit 1;
    }
    timeout 60 nc -l "$PORT" >>"$output" & listener=$!
    sleep 0.1
    remote "dd if=/dev/block/by-name/$part bs=4096 skip=$((offset/4096)) count=$((count/4096)) 2>/dev/null | busybox nc $HOST_IP $PORT"
    wait "$listener" || { echo "ERROR: chunk receive failed: $part@$offset" >&2; exit 1; }
    actual=$(stat -c %s "$output")
    [[ $actual -eq $((offset + count)) ]] || {
      echo "ERROR: short chunk: $part@$offset expected=$((offset+count)) actual=$actual" >&2
      exit 1
    }
    offset=$actual
  done
  printf '[saved] %-18s %12s bytes (verified)\n' "$part" "$expected"
done

(cd "$OUT" && sha256sum -- *.img MANIFEST.txt >SHA256SUMS)
printf 'Critical partition backups saved in %s\n' "$OUT"
