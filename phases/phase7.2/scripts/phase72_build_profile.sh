#!/bin/bash
# Build Phase 7.2 independent profile from the immutable Phase 7.1 artifact.
# Adds early stock charger/CP/auth/thermal module loading before ADSP bring-up.
# Never modifies Phase 7.1, 7.0, 6.0, 5.8, v22, partitions, HyperOS or boot image.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PHASE_DIR=$(cd "$HERE/.." && pwd)
REPO=$(cd "$PHASE_DIR/../.." && pwd)
ASSETS="$PHASE_DIR/assets"
WORKROOT=${WORKROOT:-/home/lucas/yupei-phase7-work}
PARENT71=${PARENT71:-/home/lucas/yupei-phase7-work/phase7.1-battery-exposure-v1/rootfs-phase7.1-battery-exposure-v1.tar.gz}
EXPECTED71=${EXPECTED71:-8826f0bc156fe7c0242c21362b4dd2494d39ff5e40b59c250e2b747fd16b32ad}
EXPECTED70=${EXPECTED70:-422950d99211e9fe03799d85c7d92f0c9968b9db1be6e0e8f3efae572d3d393e}
EXPECTED_V22=${EXPECTED_V22:-d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a}
EXPECTED_BOOT=${EXPECTED_BOOT:-d9c216f28b9affa8f7703627601be2ce14ffa4830b0bedf381d3b863742da4bc}
PROFILE_TAG=${PROFILE_TAG:-phase7.2-charger-fast-v1}
OUTDIR=${OUTDIR:-$WORKROOT/$PROFILE_TAG}
ARTIFACT=${ARTIFACT:-$OUTDIR/rootfs-$PROFILE_TAG.tar.gz}
mkdir -p "$WORKROOT/tmp" "$OUTDIR"
WORK=${WORK:-$(mktemp -d "$WORKROOT/tmp/build.XXXXXX")}
KEEP_WORK=${KEEP_WORK:-0}
cleanup(){ [ "$KEEP_WORK" = 1 ] && echo "kept $WORK" || rm -rf "$WORK"; }
trap cleanup EXIT
sha=$(sha256sum "$PARENT71" | awk '{print $1}')
[ "$sha" = "$EXPECTED71" ] || { echo "parent 7.1 SHA mismatch: $sha" >&2; exit 1; }
echo "[phase7.2] decompressing parent 7.1"
pigz -dc "$PARENT71" > "$WORK/rootfs.tar"
O="$WORK/overlay"
mkdir -p "$O/etc/systemd/system/multi-user.target.wants" "$O/etc/systemd/system/graphical.target.wants" "$O/usr/local/sbin" "$O/etc" "$O/usr/local/bin"
cat > "$O/etc/yupei-profile" <<PEOF
profile=$PROFILE_TAG
parent_profile=phase7.1-battery-exposure-v1
parent_profile_sha256=$EXPECTED71
parent_profile_70_sha256=$EXPECTED70
baseline_v22_sha256=$EXPECTED_V22
stable_boot_image_sha256=$EXPECTED_BOOT
purpose=Phase 7.2: early stock charger/CP/PD/auth/thermal module closure before ADSP, restoring DCP input/charge current and stock fast-charge negotiation; inherits Phase 7.1 battery/UPower and Phase 7.0 Ultra Deep Idle
audio_stack=FastRPC+pd-mapper+AudioReach(PAL/AGM/GSL)+Xiaomi ACDB+WirePlumber/PipeWire
idle_policy=yupei-idle-policy (reversible; RTC-guarded suspend; no forced clocks/regulators/MMIO/votes)
PEOF
chmod 0644 "$O/etc/yupei-profile"
install -m 0755 "$ASSETS/yupei-charger-modules" "$O/usr/local/sbin/yupei-charger-modules"
install -m 0644 "$ASSETS/yupei-charger-modules.service" "$O/etc/systemd/system/yupei-charger-modules.service"
ln -sfn /etc/systemd/system/yupei-charger-modules.service "$O/etc/systemd/system/multi-user.target.wants/yupei-charger-modules.service"
install -m 0755 "$ASSETS/yupei-charger-quickchg" "$O/usr/local/sbin/yupei-charger-quickchg"
install -m 0644 "$ASSETS/yupei-charger-quickchg.service" "$O/etc/systemd/system/yupei-charger-quickchg.service"
ln -sfn /etc/systemd/system/yupei-charger-quickchg.service "$O/etc/systemd/system/graphical.target.wants/yupei-charger-quickchg.service"
tar -C "$O" -rf "$WORK/rootfs.tar" --numeric-owner --owner=0 --group=0 .
echo "[phase7.2] compressing profile"
pigz -p "${PIGZ_THREADS:-4}" -6 -c "$WORK/rootfs.tar" > "$WORK/rootfs.tar.gz"
new_sha=$(sha256sum "$WORK/rootfs.tar.gz" | awk '{print $1}')
new_size=$(stat -c %s "$WORK/rootfs.tar.gz")
tmp="$ARTIFACT.tmp.$$"
cp "$WORK/rootfs.tar.gz" "$tmp"
mv -f "$tmp" "$ARTIFACT"
( cd "$OUTDIR" && sha256sum "$(basename "$ARTIFACT")" > SHA256SUMS )
cat > "$OUTDIR/PROFILE_METADATA.json" <<JEOF
{
  "profile": "$PROFILE_TAG",
  "parent_profile": "phase7.1-battery-exposure-v1",
  "parent_profile_sha256": "$EXPECTED71",
  "parent_70_sha256": "$EXPECTED70",
  "baseline_v22_sha256": "$EXPECTED_V22",
  "stable_boot_image_sha256": "$EXPECTED_BOOT",
  "artifact": "$ARTIFACT",
  "artifact_sha256": "$new_sha",
  "artifact_bytes": $new_size,
  "added_paths": [
    "/etc/yupei-profile",
    "/usr/local/sbin/yupei-charger-modules",
    "/etc/systemd/system/yupei-charger-modules.service",
    "/etc/systemd/system/multi-user.target.wants/yupei-charger-modules.service",
    "/usr/local/sbin/yupei-charger-quickchg",
    "/etc/systemd/system/yupei-charger-quickchg.service",
    "/etc/systemd/system/graphical.target.wants/yupei-charger-quickchg.service"
  ],
  "note": "Independent profile derived from immutable Phase 7.1; Phase 7.1/7.0/6.0/5.8/v22/partitions/HyperOS/boot image untouched. Stock modules only; no forced votes/registers/MMIO."
}
JEOF
cat > "$OUTDIR/ARTIFACT_STAT.txt" <<AEOF
path=$ARTIFACT
bytes=$new_size
sha256=$new_sha
built_utc=$(date -u +%FT%TZ)
parent_profile_sha256=$EXPECTED71
baseline_v22_sha256=$EXPECTED_V22
stable_boot_image_sha256=$EXPECTED_BOOT
AEOF
echo "[phase7.2] -> $ARTIFACT"
cat "$OUTDIR/ARTIFACT_STAT.txt"
