#!/bin/bash
# Build the independent Phase 6.0 hardware/audio profile from the immutable
# Phase 5.8 persistent qcom_lpm profile. Never modifies v22, the 5.8 profile or
# the stable boot image.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PHASE_DIR=$(cd "$HERE/.." && pwd)
REPO=$(cd "$PHASE_DIR/../.." && pwd)
ASSETS="$PHASE_DIR/assets"

WORKROOT=${WORKROOT:-/home/lucas/yupei-phase6-work}
BASELINE58=${BASELINE58:-$WORKROOT/baseline/rootfs-phase5.8-qcom-lpm-persist-v1.tar.gz}
EXPECTED_BASELINE58_SHA256=${EXPECTED_BASELINE58_SHA256:-01e946f9b47925672bab0f5db7131a7f9a0c187e6e4d0fed546db72b08f05556}
V22=${V22:-$WORKROOT/baseline/rootfs-v22.tar.gz}
BOOTIMG=${BOOTIMG:-$WORKROOT/baseline/boot-p30-ram4.img}
EXPECTED_V22_SHA256=${EXPECTED_V22_SHA256:-d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a}
EXPECTED_BOOT_SHA256=${EXPECTED_BOOT_SHA256:-d9c216f28b9affa8f7703627601be2ce14ffa4830b0bedf381d3b863742da4bc}
AUDIO_OUT=${AUDIO_OUT:-$WORKROOT/out}
STOCK=${STOCK:-$WORKROOT/stock}
OUTDIR=${OUTDIR:-$WORKROOT/phase6.0-hardware-audio-v1}
ARTIFACT=${ARTIFACT:-$OUTDIR/rootfs-phase6.0-hardware-audio-v1.tar.gz}
PROFILE_TAG=${PROFILE_TAG:-phase6.0-hardware-audio-v1}
POWERKEY_BIN=${POWERKEY_BIN:-}
mkdir -p "$WORKROOT/tmp"
WORK=${WORK:-$(mktemp -d "$WORKROOT/tmp/profile.XXXXXX")}
KEEP_WORK=${KEEP_WORK:-0}

cleanup() {
    if [ "$KEEP_WORK" = 1 ]; then
        echo "build workdir kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

for pair in "$BASELINE58:$EXPECTED_BASELINE58_SHA256" "$V22:$EXPECTED_V22_SHA256" "$BOOTIMG:$EXPECTED_BOOT_SHA256"; do
    f=${pair%%:*}; want=${pair#*:}
    [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }
    got=$(sha256sum "$f" | awk '{print $1}')
    [ "$got" = "$want" ] || { echo "SHA mismatch $f: $got != $want" >&2; exit 1; }
done
for f in "$AUDIO_OUT/fastrpc.tar.gz" "$AUDIO_OUT/pd-mapper" "$AUDIO_OUT/audioreach.tar.gz" "$AUDIO_OUT/audioreach-yupei-configs.tar.gz"; do
    [ -f "$f" ] || { echo "missing audio artifact: $f" >&2; exit 1; }
done
[ -d "$STOCK/vendor/lib/rfsa/adsp" ] || { echo "missing stock vendor/lib/rfsa/adsp" >&2; exit 1; }

mkdir -p "$WORK/overlay" "$OUTDIR"
echo "[build] decompressing Phase 5.8 profile"
pigz -dc "$BASELINE58" > "$WORK/rootfs.tar"

# Rootfs paths that are replaced wholesale in the new profile.
DELETE_PATHS="
./etc/yupei-profile
./usr/local/bin/yupei-gnome-shell
./usr/lib/yupei/mount-firmware
./usr/local/sbin/yupei-devnode
"
# shellcheck disable=SC2086
tar --delete -f "$WORK/rootfs.tar" $DELETE_PATHS

O="$WORK/overlay"
mkdir -p "$O/etc/systemd/system/graphical.target.wants" \
         "$O/etc/pipewire/client.conf.d" "$O/etc/pipewire/pipewire.conf.d" \
         "$O/etc/pipewire/pipewire-pulse.conf.d" \
         "$O/etc/wireplumber/wireplumber.conf.d" \
         "$O/etc/udev/rules.d" "$O/etc/acdbdata/tuna_mtp" \
         "$O/usr/local/bin" "$O/usr/local/sbin" "$O/usr/local/lib" \
         "$O/usr/lib/yupei" "$O/vendor/lib/rfsa"

cat > "$O/etc/yupei-profile" <<EOF
profile=$PROFILE_TAG
parent_profile=phase5.8-qcom-lpm-persist-v1
parent_profile_sha256=$EXPECTED_BASELINE58_SHA256
baseline_v22_sha256=$EXPECTED_V22_SHA256
stable_boot_image_sha256=$EXPECTED_BOOT_SHA256
purpose=physical buttons + AudioReach/FastRPC audio + persistent qcom_lpm sleep_disabled=0
audio_stack=FastRPC+pd-mapper+AudioReach(PAL/AGM/GSL)+Xiaomi ACDB+WirePlumber/PipeWire
EOF
chmod 0644 "$O/etc/yupei-profile"

# --- Hardware buttons / GNOME session integration ---
install -m 0755 "$ASSETS/yupei-gnome-shell" "$O/usr/local/bin/yupei-gnome-shell"
install -m 0755 "$ASSETS/mount-firmware" "$O/usr/lib/yupei/mount-firmware"
install -m 0755 "$ASSETS/yupei-devnode" "$O/usr/local/sbin/yupei-devnode"
install -m 0755 "$ASSETS/screen-power" "$O/usr/lib/yupei/screen-power"
install -m 0755 "$ASSETS/power-short" "$O/usr/lib/yupei/power-short"
install -m 0755 "$ASSETS/power-long" "$O/usr/lib/yupei/power-long"
install -m 0644 "$ASSETS/yupei-session-manager.js" "$O/usr/lib/yupei/yupei-session-manager.js"
install -m 0644 "$ASSETS/yupei-powerkey.service" "$O/etc/systemd/system/yupei-powerkey.service"
ln -sfn /etc/systemd/system/yupei-powerkey.service "$O/etc/systemd/system/graphical.target.wants/yupei-powerkey.service"

if [ -n "$POWERKEY_BIN" ]; then
    install -m 0755 "$POWERKEY_BIN" "$O/usr/local/bin/yupei-powerkey"
else
    mkdir -p "$WORK/powerkey"
    aarch64-linux-gnu-gcc -O2 -Wall -static -o "$WORK/powerkey/yupei-powerkey" "$ASSETS/yupei-powerkey.c"
    install -m 0755 "$WORK/powerkey/yupei-powerkey" "$O/usr/local/bin/yupei-powerkey"
fi

# --- Audio userspace (FastRPC, pd-mapper, AudioReach, Xiaomi configs) ---
install -m 0755 "$AUDIO_OUT/pd-mapper" "$O/usr/local/bin/pd-mapper"

mkdir -p "$WORK/audio/fastrpc" "$WORK/audio/main"
tar -C "$WORK/audio/fastrpc" -xzf "$AUDIO_OUT/fastrpc.tar.gz"
tar -C "$WORK/audio/main" -xzf "$AUDIO_OUT/audioreach.tar.gz"
tar -C "$WORK/audio/main" -xzf "$AUDIO_OUT/audioreach-yupei-configs.tar.gz"
# FastRPC: install only the daemon binaries and shared libraries (skip upstream
# systemd/udev units, tests, docs and headers; our profile owns service wiring).
if [ -d "$WORK/audio/fastrpc/usr/local/lib" ]; then
    cp -a "$WORK/audio/fastrpc/usr/local/lib/." "$O/usr/local/lib/"
fi
for b in adsprpcd cdsprpcd sdsprpcd gdsprpcd; do
    if [ -f "$WORK/audio/fastrpc/usr/local/sbin/$b" ]; then
        install -m 0755 "$WORK/audio/fastrpc/usr/local/sbin/$b" "$O/usr/local/sbin/$b"
    fi
done
# Copy all AudioReach + Xiaomi config files into the staging root (excluding
# headers, static archives, libtool files and any service/udev files).
( cd "$WORK/audio/main" && find . \( -type f -o -type l \) \
    ! -path './usr/include/*' ! -name '*.a' ! -name '*.la' \
    ! -path './usr/lib/systemd/*' ! -path './lib/systemd/*' \
    ! -path './usr/lib/udev/*' ! -path './lib/udev/*' \
    ! -path './usr/lib/sysusers.d/*' \
    ! -path './usr/share/wireplumber/scripts/90-device-detection.lua' \
    ! -path './usr/share/wireplumber/wireplumber.conf.d/90-device-detection.conf' \
    ! -path './usr/share/pipewire/pipewire-pulse.conf.d/pal-compress-offload-sink.conf' \
    -print0 ) |
    while IFS= read -r -d '' rel; do
        src="$WORK/audio/main/$rel"; dst="$O/$rel"
        install -d -m 0755 "$(dirname "$dst")"
        cp -a "$src" "$dst"
    done
# Debian PipeWire looks for modules in the multiarch module directory, while
# the upstream AudioReach build installs under /usr/lib/pipewire-0.3.
if [ -f "$O/usr/lib/pipewire-0.3/libpipewire-module-pal.so" ]; then
    install -d -m 0755 "$O/usr/lib/aarch64-linux-gnu/pipewire-0.3"
    ln -sfn /usr/lib/pipewire-0.3/libpipewire-module-pal.so \
        "$O/usr/lib/aarch64-linux-gnu/pipewire-0.3/libpipewire-module-pal.so"
fi
# AudioReach configs land in /etc/{card-defs.xml,resourcemanager*,...}.
# Also install stock /vendor/lib/rfsa/adsp required by adsprpcd/AudioReach.
cp -a "$STOCK/vendor/lib/rfsa/adsp/." "$O/vendor/lib/rfsa/adsp/"
chmod -R u+rwX,go+rX,go-w "$O/vendor/lib/rfsa/adsp"

# Audio systemd units and enablement.
install -m 0644 "$ASSETS/yupei-pd-mapper.service" "$O/etc/systemd/system/yupei-pd-mapper.service"
install -m 0644 "$ASSETS/yupei-audiopd.service" "$O/etc/systemd/system/yupei-audiopd.service"
install -m 0644 "$ASSETS/yupei-dsp.service" "$O/etc/systemd/system/yupei-dsp.service"
install -m 0644 "$ASSETS/yupei-audio-modules.service" "$O/etc/systemd/system/yupei-audio-modules.service"
install -m 0755 "$ASSETS/start-adsp" "$O/usr/lib/yupei/start-adsp"
install -m 0755 "$ASSETS/load-audio-modules" "$O/usr/lib/yupei/load-audio-modules"
install -m 0755 "$ASSETS/wait-audio-card" "$O/usr/lib/yupei/wait-audio-card"
mkdir -p "$O/etc/systemd/system/graphical.target.wants"
ln -sfn /etc/systemd/system/yupei-pd-mapper.service "$O/etc/systemd/system/graphical.target.wants/yupei-pd-mapper.service"
ln -sfn /etc/systemd/system/yupei-audiopd.service "$O/etc/systemd/system/graphical.target.wants/yupei-audiopd.service"
ln -sfn /etc/systemd/system/yupei-dsp.service "$O/etc/systemd/system/graphical.target.wants/yupei-dsp.service"
ln -sfn /etc/systemd/system/yupei-audio-modules.service "$O/etc/systemd/system/graphical.target.wants/yupei-audio-modules.service"

# udev + PipeWire/WirePlumber configs (from archpad's validated layouts).
install -m 0644 "$ASSETS/udev/70-yupei-audio.rules" "$O/etc/udev/rules.d/70-yupei-audio.rules"
install -m 0644 "$ASSETS/pipewire/client.conf.d/50-yupei-upmix.conf" "$O/etc/pipewire/client.conf.d/50-yupei-upmix.conf"
install -m 0644 "$ASSETS/pipewire/pipewire.conf.d/50-yupei-pal.conf" "$O/etc/pipewire/pipewire.conf.d/50-yupei-pal.conf"
install -m 0644 "$ASSETS/pipewire/pipewire-pulse.conf.d/50-yupei-upmix.conf" "$O/etc/pipewire/pipewire-pulse.conf.d/50-yupei-upmix.conf"
install -m 0644 "$ASSETS/wireplumber/wireplumber.conf.d/50-yupei.conf" "$O/etc/wireplumber/wireplumber.conf.d/50-yupei.conf"

# Append the overlay to the baseline tar stream.
tar -C "$O" -rf "$WORK/rootfs.tar" --numeric-owner --owner=0 --group=0 .

# Remove the previous artifact/directory contents if rebuilding, then replace atomically.
mkdir -p "$OUTDIR"
echo "[build] compressing Phase 6.0 profile"
pigz -p "${PIGZ_THREADS:-4}" -6 -c "$WORK/rootfs.tar" > "$WORK/rootfs.tar.gz"
new_sha=$(sha256sum "$WORK/rootfs.tar.gz" | awk '{print $1}')
new_size=$(stat -c %s "$WORK/rootfs.tar.gz")
tmp_artifact="$ARTIFACT.tmp.$$"
cp "$WORK/rootfs.tar.gz" "$tmp_artifact"
mv -f "$tmp_artifact" "$ARTIFACT"
( cd "$OUTDIR" && sha256sum "$(basename "$ARTIFACT")" > SHA256SUMS )
cat > "$OUTDIR/PROFILE_METADATA.json" <<EOF
{
  "profile": "$PROFILE_TAG",
  "parent_profile": "phase5.8-qcom-lpm-persist-v1",
  "parent_profile_sha256": "$EXPECTED_BASELINE58_SHA256",
  "baseline_v22_sha256": "$EXPECTED_V22_SHA256",
  "stable_boot_image_sha256": "$EXPECTED_BOOT_SHA256",
  "artifact": "$ARTIFACT",
  "artifact_sha256": "$new_sha",
  "artifact_bytes": $new_size,
  "audio_artifacts": {
    "fastrpc_sha256": "$(sha256sum "$AUDIO_OUT/fastrpc.tar.gz" | awk '{print $1}')",
    "pd-mapper_sha256": "$(sha256sum "$AUDIO_OUT/pd-mapper" | awk '{print $1}')",
    "audioreach_sha256": "$(sha256sum "$AUDIO_OUT/audioreach.tar.gz" | awk '{print $1}')",
    "audioreach_configs_sha256": "$(sha256sum "$AUDIO_OUT/audioreach-yupei-configs.tar.gz" | awk '{print $1}')"
  },
  "note": "Derived from immutable 5.8 profile; v22, 5.8 and boot-p30-ram4.img untouched. Full system suspend remains unvalidated."
}
EOF
cat > "$OUTDIR/ARTIFACT_STAT.txt" <<EOF
path=$ARTIFACT
bytes=$new_size
sha256=$new_sha
built_utc=$(date -u +%FT%TZ)
parent_profile_sha256=$EXPECTED_BASELINE58_SHA256
baseline_v22_sha256=$EXPECTED_V22_SHA256
stable_boot_image_sha256=$EXPECTED_BOOT_SHA256
EOF
echo "[build] -> $ARTIFACT"
cat "$OUTDIR/ARTIFACT_STAT.txt"
