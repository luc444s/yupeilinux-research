#!/bin/bash
# x86_64 -> AArch64 build retaining Yupei Arch's Mesa configuration.
set -euo pipefail

TOP=${TOP:-/home/lucas/yupeilinux_research/phases/phase4.0}
WORK=${WORK:-/tmp/opencode/phase4}
SYSROOT=${YUPEI_SYSROOT:-$WORK/sysroot-arm64}
SRC=${MESA_SRC:-$WORK/src/mesa}
BUILD=${MESA_BUILD:-$WORK/cross-build/mesa}
DEST=${MESA_DEST:-$WORK/cross-dest/mesa}
OUT=${MESA_OUT:-$WORK/artifacts}
MESON=${MESON:-$WORK/native-tools/bin/meson}
NATIVE_WAYLAND=${NATIVE_WAYLAND:-$WORK/native-wayland}
PREFIX=/opt/yupei/graphics/mesa
CROSS=$WORK/aarch64-debian13.ini
PKG_WRAPPER=$WORK/aarch64-pkg-config
CC_WRAPPER=$WORK/aarch64-linux-gnu-gcc-sysroot
CXX_WRAPPER=$WORK/aarch64-linux-gnu-g++-sysroot

test "$(uname -m)" = x86_64
test -x "$MESON"
test -x "$NATIVE_WAYLAND/usr/bin/wayland-scanner"
test -e "$SYSROOT/usr/lib/aarch64-linux-gnu/libc.so.6"
test "$(git -C "$SRC" rev-parse HEAD)" = b5ba6d998cce717e477eba32a73721c61c4a03f7

install -m755 "$TOP/mesa/aarch64-pkg-config" "$PKG_WRAPPER"
cat > "$CC_WRAPPER" <<EOF
#!/bin/sh
exec /usr/bin/aarch64-linux-gnu-gcc --sysroot="$SYSROOT" -isystem "$SYSROOT/usr/include/aarch64-linux-gnu" -isystem "$SYSROOT/usr/include" "\$@"
EOF
cat > "$CXX_WRAPPER" <<EOF
#!/bin/sh
exec /usr/bin/aarch64-linux-gnu-g++ --sysroot="$SYSROOT" -isystem "$SYSROOT/usr/include/aarch64-linux-gnu" -isystem "$SYSROOT/usr/include" "\$@"
EOF
chmod 755 "$CC_WRAPPER" "$CXX_WRAPPER"
sed -e "s|@SYSROOT@|$SYSROOT|g" \
    -e "s|@PKG_CONFIG_WRAPPER@|$PKG_WRAPPER|g" \
    -e "s|@CC_WRAPPER@|$CC_WRAPPER|g" \
    -e "s|@CXX_WRAPPER@|$CXX_WRAPPER|g" \
    "$TOP/mesa/aarch64-debian13.ini.in" > "$CROSS"
export YUPEI_SYSROOT=$SYSROOT
export QEMU_LD_PREFIX=$SYSROOT
# Mesa build-time generators must be x86_64. Debian 13's newer scanner is
# extracted separately so the Ubuntu host's older Wayland cannot be selected.
export PATH="$NATIVE_WAYLAND/usr/bin:$PATH"
export PKG_CONFIG_PATH="$NATIVE_WAYLAND/usr/lib/x86_64-linux-gnu/pkgconfig:$NATIVE_WAYLAND/usr/share/pkgconfig"

# Fail before Meson if pkg-config resolves outside the isolated target root.
for package in libdrm wayland-client wayland-server wayland-egl-backend libelf libzstd expat; do
  path=$($PKG_WRAPPER --path "$package")
  case "$path" in "$SYSROOT"/*) ;; *) echo "host contamination: $package -> $path" >&2; exit 1;; esac
done

rm -rf "$BUILD" "$DEST"
"$MESON" setup "$BUILD" "$SRC" --cross-file "$CROSS" \
  --prefix="$PREFIX" --libdir=lib --buildtype=release \
  -Dplatforms=wayland -Dglx=disabled -Dglvnd=enabled -Degl=enabled \
  -Dgbm=enabled -Dgles1=disabled -Dgallium-drivers=zink \
  -Dvulkan-drivers=freedreno -Dfreedreno-kmds=msm,kgsl \
  -Dllvm=disabled -Dvalgrind=disabled -Dlibunwind=disabled \
  -Dbuild-tests=false -Dvideo-codecs= -Dtools=
"$MESON" compile -C "$BUILD" -j "$(nproc)"
DESTDIR="$DEST" "$MESON" install -C "$BUILD" --no-rebuild

mkdir -p "$OUT"
tar -C "$DEST" -czf "$OUT/mesa-yupei-debian-arm64.tar.gz" opt
git -C "$SRC" log -1 --format='mesa %H %cI' > "$OUT/mesa-yupei.version"
sha256sum "$OUT/mesa-yupei-debian-arm64.tar.gz" > "$OUT/mesa-yupei-debian-arm64.tar.gz.sha256"
