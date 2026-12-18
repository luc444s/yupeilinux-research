#!/bin/bash
# Debian ARM64 adaptation of /tmp/opencode/archpad/mesa/build-mesa.sh.
# Run inside the Phase 4 ARM64 build chroot.
set -euo pipefail

MESA_REF=${MESA_REF:-b5ba6d998cce717e477eba32a73721c61c4a03f7}
WORK=${WORK:-/build/yupei}
ARTIFACTS=${ARTIFACTS:-/artifacts}
PREFIX=/opt/yupei/graphics/mesa
SRC=$WORK/mesa
BUILD=$WORK/mesa-build
DEST=$WORK/mesa-dest

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  build-essential git meson ninja-build pkg-config python3-mako \
  python3-packaging python3-yaml python3-ply bison flex glslang-tools \
  spirv-tools libdrm-dev libwayland-dev wayland-protocols libglvnd-dev \
  libelf-dev libzstd-dev libexpat1-dev libx11-dev libxext-dev \
  libxfixes-dev libxshmfence-dev libxxf86vm-dev libxrandr-dev

mkdir -p "$WORK" "$ARTIFACTS"
if [ ! -d "$SRC/.git" ]; then
  git clone --filter=blob:none https://gitlab.freedesktop.org/mesa/mesa.git "$SRC"
fi
git -C "$SRC" fetch --depth 1 origin "$MESA_REF"
git -C "$SRC" checkout --detach FETCH_HEAD
python3 -I /phase4/mesa/0001-freedreno-add-Adreno-825.patch.py \
  "$SRC/src/freedreno/common/freedreno_devices.py"

meson setup --wipe "$BUILD" "$SRC" \
  --prefix="$PREFIX" --libdir=lib --buildtype=release \
  -Dplatforms=wayland -Dglx=disabled -Dglvnd=enabled -Degl=enabled \
  -Dgbm=enabled -Dgles1=disabled -Dgallium-drivers=zink \
  -Dvulkan-drivers=freedreno -Dfreedreno-kmds=msm,kgsl \
  -Dllvm=disabled -Dvalgrind=disabled -Dlibunwind=disabled \
  -Dbuild-tests=false -Dvideo-codecs= -Dtools=
ninja -C "$BUILD"
rm -rf "$DEST"
DESTDIR="$DEST" ninja -C "$BUILD" install
tar -C "$DEST" -czf "$ARTIFACTS/mesa-yupei-debian-arm64.tar.gz" opt
git -C "$SRC" log -1 --format='mesa %H %cI' > "$ARTIFACTS/mesa-yupei.version"
sha256sum "$ARTIFACTS/mesa-yupei-debian-arm64.tar.gz" \
  > "$ARTIFACTS/mesa-yupei-debian-arm64.tar.gz.sha256"
