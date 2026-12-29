#!/bin/bash
# Build Phase 7.0 independent persistent profile from the immutable Phase 6.0
# artifact. Never modifies Phase 6.0, Phase 5.8, v22, archive or boot image.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PHASE_DIR=$(cd "$HERE/.." && pwd)
REPO=$(cd "$PHASE_DIR/../.." && pwd)
ASSETS="$PHASE_DIR/assets"
WORKROOT=${WORKROOT:-/home/lucas/yupei-phase7-work}
PARENT60=${PARENT60:-/home/lucas/yupei-phase6-work/phase6.0-hardware-audio-v1/rootfs-phase6.0-hardware-audio-v1.tar.gz}
EXPECTED60=${EXPECTED60:-e97a3da0a79a0049984b3aa9d1b39be0d55057145250e781733abb889e48ec60}
EXPECTED_V22=${EXPECTED_V22:-d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a}
EXPECTED_BOOT=${EXPECTED_BOOT:-d9c216f28b9affa8f7703627601be2ce14ffa4830b0bedf381d3b863742da4bc}
PROFILE_TAG=${PROFILE_TAG:-phase7.0-ultra-deep-idle-v1}
OUTDIR=${OUTDIR:-$WORKROOT/$PROFILE_TAG}
ARTIFACT=${ARTIFACT:-$OUTDIR/rootfs-$PROFILE_TAG.tar.gz}
mkdir -p "$WORKROOT/tmp" "$OUTDIR"
WORK=${WORK:-$(mktemp -d "$WORKROOT/tmp/build.XXXXXX")}
KEEP_WORK=${KEEP_WORK:-0}
cleanup(){ [ "$KEEP_WORK" = 1 ] && echo "kept $WORK" || rm -rf "$WORK"; }
trap cleanup EXIT
sha=$(sha256sum "$PARENT60" | awk '{print $1}')
[ "$sha" = "$EXPECTED60" ] || { echo "parent 6.0 SHA mismatch: $sha" >&2; exit 1; }
echo "[phase7] decompressing parent 6.0"
pigz -dc "$PARENT60" > "$WORK/rootfs.tar"
DELETE_PATHS="
./etc/yupei-profile
./usr/local/bin/yupei-power-report
./usr/local/bin/yupei-display.py
./usr/local/sbin/yupei-battery-telemetry
./usr/local/sbin/yupei-audio-idle
./usr/local/sbin/yupei-suspend-guard
./usr/local/sbin/yupei-idle-policy
./etc/systemd/system/yupei-battery-telemetry.service
./etc/systemd/system/yupei-battery-telemetry.timer
./etc/systemd/system/graphical.target.wants/yupei-battery-telemetry.service
./etc/systemd/system/timers.target.wants/yupei-battery-telemetry.timer
"
# shellcheck disable=SC2086
tar --delete -f "$WORK/rootfs.tar" $DELETE_PATHS 2>/dev/null || true
O="$WORK/overlay"
mkdir -p "$O/etc/systemd/system/graphical.target.wants" "$O/etc/systemd/system/timers.target.wants" "$O/usr/local/bin" "$O/usr/local/sbin" "$O/etc"
cat > "$O/etc/yupei-profile" <<PEOF
profile=$PROFILE_TAG
parent_profile=phase6.0-hardware-audio-v1
parent_profile_sha256=$EXPECTED60
baseline_v22_sha256=$EXPECTED_V22
stable_boot_image_sha256=$EXPECTED_BOOT
purpose=Phase 7.0 Ultra Deep Idle: guarded suspend, dynamic audio release, fixed Qualcomm/RPMh telemetry, battery/thermal preserved, full audio retained
audio_stack=FastRPC+pd-mapper+AudioReach(PAL/AGM/GSL)+Xiaomi ACDB+WirePlumber/PipeWire
idle_policy=yupei-idle-policy (reversible; RTC-guarded suspend; no forced clocks/regulators/MMIO/votes)
PEOF
chmod 0644 "$O/etc/yupei-profile"
install -m 0755 "$PHASE_DIR/scripts/yupei-power-report" "$O/usr/local/bin/yupei-power-report"
install -m 0755 "$PHASE_DIR/scripts/yupei-display.py" "$O/usr/local/bin/yupei-display.py"
install -m 0755 "$ASSETS/yupei-battery-telemetry" "$O/usr/local/sbin/yupei-battery-telemetry"
install -m 0755 "$ASSETS/yupei-audio-idle" "$O/usr/local/sbin/yupei-audio-idle"
install -m 0755 "$ASSETS/yupei-suspend-guard" "$O/usr/local/sbin/yupei-suspend-guard"
install -m 0755 "$ASSETS/yupei-idle-policy" "$O/usr/local/sbin/yupei-idle-policy"
install -m 0644 "$ASSETS/yupei-battery-telemetry.service" "$O/etc/systemd/system/yupei-battery-telemetry.service"
cat > "$O/etc/systemd/system/yupei-battery-telemetry.timer" <<'TEOF'
[Unit]
Description=Delayed Yupei battery gauge telemetry (after boot/audio bring-up)

[Timer]
OnBootSec=90s
OnUnitActiveSec=0
Unit=yupei-battery-telemetry.service
AccuracySec=1s

[Install]
WantedBy=timers.target
TEOF
chmod 0644 "$O/etc/systemd/system/yupei-battery-telemetry.timer"
if [ "${ENABLE_BATTERY_SERVICE:-1}" = 1 ]; then
    ln -sfn /etc/systemd/system/yupei-battery-telemetry.timer "$O/etc/systemd/system/timers.target.wants/yupei-battery-telemetry.timer"
fi
# Optional manual/reversible idle policy unit (not auto-suspending on boot).
cat > "$O/etc/systemd/system/yupei-idle-policy.service" <<'UEOF'
[Unit]
Description=Yupei Ultra Deep Idle policy helper (manual/reversible)
After=yupei-dsp.service yupei-battery-telemetry.service graphical.target
ConditionPathExists=/etc/yupei-idle-policy.enable

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/yupei-idle-policy audio-auto

[Install]
WantedBy=multi-user.target
UEOF
chmod 0644 "$O/etc/systemd/system/yupei-idle-policy.service"
tar -C "$O" -rf "$WORK/rootfs.tar" --numeric-owner --owner=0 --group=0 .
echo "[phase7] compressing profile"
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
  "parent_profile": "phase6.0-hardware-audio-v1",
  "parent_profile_sha256": "$EXPECTED60",
  "baseline_v22_sha256": "$EXPECTED_V22",
  "stable_boot_image_sha256": "$EXPECTED_BOOT",
  "artifact": "$ARTIFACT",
  "artifact_sha256": "$new_sha",
  "artifact_bytes": $new_size,
  "added_paths": [
    "/etc/yupei-profile",
    "/usr/local/bin/yupei-power-report",
    "/usr/local/bin/yupei-display.py",
    "/usr/local/sbin/yupei-battery-telemetry",
    "/usr/local/sbin/yupei-audio-idle",
    "/usr/local/sbin/yupei-suspend-guard",
    "/usr/local/sbin/yupei-idle-policy",
    "/etc/systemd/system/yupei-battery-telemetry.service",
    "/etc/systemd/system/yupei-battery-telemetry.timer",
    "/etc/systemd/system/yupei-idle-policy.service"
  ],
  "note": "Independent profile derived from immutable 6.0; Phase 6.0/5.8/v22/archive/boot image untouched."
}
JEOF
cat > "$OUTDIR/ARTIFACT_STAT.txt" <<AEOF
path=$ARTIFACT
bytes=$new_size
sha256=$new_sha
built_utc=$(date -u +%FT%TZ)
parent_profile_sha256=$EXPECTED60
baseline_v22_sha256=$EXPECTED_V22
stable_boot_image_sha256=$EXPECTED_BOOT
AEOF
echo "[phase7] -> $ARTIFACT"
cat "$OUTDIR/ARTIFACT_STAT.txt"
