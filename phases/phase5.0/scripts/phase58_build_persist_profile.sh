#!/bin/bash
# Build a persistent Phase 5.8 profile rootfs from the immutable v22 archive.
# Adds a systemd oneshot that loads qcom_lpm and writes sleep_disabled=0.
# Never modifies the baseline rootfs or the stable boot image.
set -euo pipefail

BASELINE=${BASELINE:-/mnt/no-tocar/yupei-archive-20261217/phase5.0/baseline/rootfs-v22.tar.gz}
EXPECTED_BASELINE_SHA256=${EXPECTED_BASELINE_SHA256:-d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a}
OUTDIR=${OUTDIR:-/mnt/no-tocar/yupei-archive-20261217/phase5.0/phase5.8-qcom-lpm-persist-v1}
ARTIFACT=${ARTIFACT:-$OUTDIR/rootfs-phase5.8-qcom-lpm-persist-v1.tar.gz}
PROFILE_TAG=${PROFILE_TAG:-phase5.8-qcom-lpm-persist-v1}
WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/phase58-profile-build.XXXXXX")}
KEEP_WORK=${KEEP_WORK:-0}

cleanup() {
    if [ "$KEEP_WORK" = 1 ]; then
        echo "build workdir kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

[ -f "$BASELINE" ] || { echo "missing baseline: $BASELINE" >&2; exit 1; }
base_sha=$(sha256sum "$BASELINE" | awk '{print $1}')
[ "$base_sha" = "$EXPECTED_BASELINE_SHA256" ] || {
    echo "baseline SHA mismatch: $base_sha (expected $EXPECTED_BASELINE_SHA256)" >&2
    exit 1
}

mkdir -p "$OUTDIR" "$WORK/stage/etc/systemd/system/multi-user.target.wants" "$WORK/stage/usr/local/sbin" "$WORK/stage/etc"
cat > "$WORK/stage/etc/yupei-profile" <<EOF
profile=$PROFILE_TAG
baseline_sha256=$base_sha
purpose=persist qcom_lpm load + sleep_disabled=0 via systemd
EOF

cat > "$WORK/stage/usr/local/sbin/yupei-qcom-lpm-enable.sh" <<'EOF'
#!/bin/sh
# Phase 5.8 profile: load qcom_lpm and enable the stock deep-idle setting.
# Runtime-only; rollback: echo 1 > sleep_disabled, echo menu > current_governor,
# then clean reboot (qcom_lpm has no module_exit).
set -eu
/usr/local/sbin/yupei-modload.sh qcom_lpm
test -r /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled
echo 0 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled
gov=/sys/devices/system/cpu/cpuidle/current_governor
if [ "$(cat "$gov")" != "qcom-cpu-lpm" ]; then
    echo qcom-cpu-lpm > "$gov"
fi
test "$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled)" = "0"
test "$(cat "$gov")" = "qcom-cpu-lpm"
test "$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled)" = "0"
EOF
chmod 0755 "$WORK/stage/usr/local/sbin/yupei-qcom-lpm-enable.sh"
chmod 0644 "$WORK/stage/etc/yupei-profile"

cat > "$WORK/stage/etc/systemd/system/yupei-qcom-lpm.service" <<'EOF'
[Unit]
Description=Load qcom_lpm and enable deep CPU idle (Phase 5.8 profile)
After=yupei-vendor-modules.service
Wants=yupei-vendor-modules.service
Before=graphical.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/yupei-qcom-lpm-enable.sh

[Install]
WantedBy=multi-user.target
EOF
chmod 0644 "$WORK/stage/etc/systemd/system/yupei-qcom-lpm.service"
ln -s /etc/systemd/system/yupei-qcom-lpm.service \
    "$WORK/stage/etc/systemd/system/multi-user.target.wants/yupei-qcom-lpm.service"

echo "[build] decompressing baseline (sha256=$base_sha)"
pigz -dc "$BASELINE" > "$WORK/rootfs.tar"
# Append only the new files/symlink; parent directories already exist in v22.
tar -C "$WORK/stage" -rf "$WORK/rootfs.tar" \
    --numeric-owner --owner=0 --group=0 \
    ./etc/yupei-profile \
    ./usr/local/sbin/yupei-qcom-lpm-enable.sh \
    ./etc/systemd/system/yupei-qcom-lpm.service \
    ./etc/systemd/system/multi-user.target.wants/yupei-qcom-lpm.service
echo "[build] compressing profile artifact"
pigz -p "${PIGZ_THREADS:-4}" -6 -c "$WORK/rootfs.tar" > "$WORK/rootfs.tar.gz"

new_sha=$(sha256sum "$WORK/rootfs.tar.gz" | awk '{print $1}')
new_size=$(stat -c %s "$WORK/rootfs.tar.gz")
tmp_artifact="$ARTIFACT.tmp.$$"
cp "$WORK/rootfs.tar.gz" "$tmp_artifact"
mv -f "$tmp_artifact" "$ARTIFACT"
(
    cd "$OUTDIR"
    sha256sum "$(basename "$ARTIFACT")" > SHA256SUMS
)
cat > "$OUTDIR/PROFILE_METADATA.json" <<EOF
{
  "profile": "$PROFILE_TAG",
  "baseline": "$BASELINE",
  "baseline_sha256": "$base_sha",
  "artifact": "$ARTIFACT",
  "artifact_sha256": "$new_sha",
  "artifact_bytes": $new_size,
  "added_paths": [
    "/etc/yupei-profile",
    "/usr/local/sbin/yupei-qcom-lpm-enable.sh",
    "/etc/systemd/system/yupei-qcom-lpm.service",
    "/etc/systemd/system/multi-user.target.wants/yupei-qcom-lpm.service"
  ],
  "note": "Appends profile files to the v22 tar stream; baseline archive and boot image untouched."
}
EOF
cat > "$OUTDIR/ARTIFACT_STAT.txt" <<EOF
path=$ARTIFACT
bytes=$new_size
sha256=$new_sha
built_utc=$(date -u +%FT%TZ)
baseline_sha256=$base_sha
EOF
echo "[build] -> $ARTIFACT"
cat "$OUTDIR/ARTIFACT_STAT.txt"
