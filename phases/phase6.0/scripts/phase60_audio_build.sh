#!/usr/bin/env bash
# Rebuild the Phase 6.0 audio userspace + Xiaomi configs using the native
# x86_64 cross toolchain against the Debian 13 arm64 sysroot (glibc 2.41,
# PipeWire 1.4.2). No QEMU compilation and no Arch ABI drift.
# Outputs: $OUT/{fastrpc.tar.gz,pd-mapper,audioreach.tar.gz,audioreach-yupei-configs.tar.gz}
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
CROSS="$HERE/cross"
TOP="$HERE/upstream/archpad"
STOCK=${STOCK:-/mnt/no-tocar/yupei-archive-20261217/phase6.0/stock}
ARCHIVE=${ARCHIVE:-/mnt/no-tocar/yupei-archive-20261217/phase6.0}
SYSROOT=${SYSROOT:-$ARCHIVE/sysroot}
OUT=${OUT:-$ARCHIVE/out}
mkdir -p "$OUT"

if ! docker image inspect yupei-phase6-cross >/dev/null 2>&1; then
    docker build --platform linux/amd64 -t yupei-phase6-cross -f "$CROSS/Dockerfile.cross" "$CROSS"
fi
if [ ! -f "$SYSROOT/usr/include/glib-2.0/glib.h" ]; then
    docker run --rm --platform linux/amd64 \
        -v "$ARCHIVE:/work" -v "$CROSS/get_sysroot.sh:/get_sysroot.sh:ro" \
        yupei-phase6-cross /get_sysroot.sh
fi
docker run --rm --platform linux/amd64 \
    -v "$SYSROOT:/sysroot" -v "$ARCHIVE:/work" \
    -v "$CROSS/cross_build_audio.sh:/cross_build_audio.sh:ro" \
    -e JOBS=${JOBS:-4} yupei-phase6-cross /cross_build_audio.sh
cp -a "$ARCHIVE/out-cross/fastrpc.tar.gz" "$ARCHIVE/out-cross/pd-mapper" \
      "$ARCHIVE/out-cross/audioreach.tar.gz" "$ARCHIVE/out-cross/BUILD_COMMITS.txt" "$OUT/"
# Regenerate the Xiaomi audio configs from the extracted stock ROM (native
# python3/perl; no target code is executed).
STOCK="$STOCK" OUT="$OUT" "$TOP/audioreach/device-configs.sh"
echo "audio build artifacts in $OUT:"
ls -lh "$OUT"
