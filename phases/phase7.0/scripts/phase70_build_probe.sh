#!/bin/bash
# Build a temporary Phase 7.0 probe profile derived from the immutable Phase 6.0
# artifact. Audio services/modules are NOT started at boot so we can test which
# audio kernel component blocks APSS low-power states. Never modifies 6.0, 5.8,
# v22, the boot image or any partition.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PHASE_DIR=$(cd "$HERE/.." && pwd)
REPO=$(cd "$PHASE_DIR/../.." && pwd)
WORKROOT=${WORKROOT:-/home/lucas/yupei-phase7-work}
PARENT60=${PARENT60:-/home/lucas/yupei-phase6-work/phase6.0-hardware-audio-v1/rootfs-phase6.0-hardware-audio-v1.tar.gz}
EXPECTED60=e97a3da0a79a0049984b3aa9d1b39be0d55057145250e781733abb889e48ec60
OUTDIR=${OUTDIR:-$WORKROOT/probe}
ARTIFACT=${ARTIFACT:-$OUTDIR/rootfs-phase7.0-probe.tar.gz}
mkdir -p "$WORKROOT/tmp" "$OUTDIR"
WORK=${WORK:-$(mktemp -d "$WORKROOT/tmp/probe.XXXXXX")}
KEEP_WORK=${KEEP_WORK:-0}
cleanup(){ [ "$KEEP_WORK" = 1 ] && echo "kept $WORK" || rm -rf "$WORK"; }
trap cleanup EXIT
sha=$(sha256sum "$PARENT60" | awk '{print $1}')
[ "$sha" = "$EXPECTED60" ] || { echo "parent 6.0 SHA mismatch: $sha" >&2; exit 1; }
echo "[probe] decompressing phase6"
pigz -dc "$PARENT60" > "$WORK/rootfs.tar"
DELETE_PATHS="
./etc/yupei-profile
./etc/systemd/system/graphical.target.wants/yupei-pd-mapper.service
./etc/systemd/system/graphical.target.wants/yupei-audiopd.service
./etc/systemd/system/graphical.target.wants/yupei-dsp.service
./etc/systemd/system/graphical.target.wants/yupei-audio-modules.service
"
# shellcheck disable=SC2086
tar --delete -f "$WORK/rootfs.tar" $DELETE_PATHS
O="$WORK/overlay"
mkdir -p "$O/etc/systemd/system/graphical.target.wants" "$O/usr/local/bin" "$O/usr/local/sbin"
cat > "$O/etc/yupei-profile" <<'PEOF'
profile=phase7.0-probe-audio-isolation-v1
parent_profile=phase6.0-hardware-audio-v1
parent_profile_sha256=e97a3da0a79a0049984b3aa9d1b39be0d55057145250e781733abb889e48ec60
purpose=Phase 7.0 probe: no audio modules/userspace at boot; battery+ADSP telemetry only
PEOF
install -m 0755 "$PHASE_DIR/scripts/yupei-power-report" "$O/usr/local/bin/yupei-power-report"
cat > "$O/usr/local/sbin/yupei-battery-adsp" <<'SEOF'
#!/bin/sh
# Minimal Phase 5.8-equivalent telemetry: link ADSP firmware, load gauge closure,
# boot ADSP (CDSP stays offline). No audio PD/pd-mapper/audio modules.
set -u
for f in /vendor/firmware_mnt/image/adsp.* /vendor/firmware_mnt/image/adsp_dtb.*; do
    [ -f "$f" ] || continue
    ln -sfn "$f" "/lib/firmware/$(basename "$f")"
done
/usr/local/sbin/yupei-modload.sh mca_qcom_battery_gauge 2>&1 | tail -20
R=
for r in /sys/class/remoteproc/remoteproc*; do
    [ -e "$r/name" ] || continue
    [ "$(cat "$r/name" 2>/dev/null)" = "3000000.remoteproc-adsp" ] && R=$r
done
if [ -n "$R" ]; then
    [ "$(cat "$R/state" 2>/dev/null)" = "offline" ] && echo start > "$R/state" 2>/dev/null || true
fi
i=0; while [ $i -lt 40 ]; do
    [ -s /sys/class/xm_power/fg_master/vbatt ] && break
    sleep 0.5; i=$((i+1))
done
echo "battery-adsp: adsp=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null) vbatt=$(cat /sys/class/xm_power/fg_master/vbatt 2>/dev/null) ibatt=$(cat /sys/class/xm_power/fg_master/ibatt 2>/dev/null)"
SEOF
chmod 0755 "$O/usr/local/sbin/yupei-battery-adsp"
cat > "$O/etc/systemd/system/yupei-battery-adsp.service" <<'UEOF'
[Unit]
Description=Phase 7 probe minimal ADSP + battery gauge telemetry
After=yupei-firmware.service yupei-vendor-modules.service
Wants=yupei-firmware.service yupei-vendor-modules.service
Before=graphical.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/yupei-battery-adsp
TimeoutStartSec=45
[Install]
WantedBy=graphical.target
UEOF
ln -sfn /etc/systemd/system/yupei-battery-adsp.service "$O/etc/systemd/system/graphical.target.wants/yupei-battery-adsp.service"
tar -C "$O" -rf "$WORK/rootfs.tar" --numeric-owner --owner=0 --group=0 .
echo "[probe] compressing"
pigz -p 4 -6 -c "$WORK/rootfs.tar" > "$WORK/rootfs.tar.gz"
mv -f "$WORK/rootfs.tar.gz" "$ARTIFACT"
sha256sum "$ARTIFACT" | tee "$OUTDIR/SHA256SUMS"
ls -l "$ARTIFACT"
