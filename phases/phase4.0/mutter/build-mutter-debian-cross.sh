#!/bin/bash
# Debian 13 ARM64 build of Mutter 48 with Yupei Arch's display patches.
# 0001 (split scanout) applies unchanged. 0002 is adapted to Mutter 48's
# MetaEgl-based choose_gbm_format signature. 0003 (backlight sysfs curve)
# targets a backlight backend introduced after 48 and is documented separately.
set -euo pipefail

TOP=${TOP:-/home/lucas/yupeilinux_research/phases/phase4.0}
WORK=${WORK:-/tmp/opencode/phase4}
SYSROOT=${YUPEI_SYSROOT:-$WORK/sysroot-arm64}
SRC=${MUTTER_SRC:-$WORK/src/mutter48}
BUILD=${MUTTER_BUILD:-$WORK/cross-build/mutter}
DEST=${MUTTER_DEST:-$WORK/cross-dest/mutter}
OUT=${MUTTER_OUT:-$WORK/artifacts}
MESON=${MESON:-$WORK/native-tools/bin/meson}
NATIVE_WAYLAND=${NATIVE_WAYLAND:-$WORK/native-wayland}
CROSS=${MUTTER_CROSS:-$WORK/aarch64-debian13-mutter.ini}
PKG_WRAPPER=$WORK/aarch64-pkg-config
CC_WRAPPER=$WORK/aarch64-linux-gnu-gcc-sysroot
CXX_WRAPPER=$WORK/aarch64-linux-gnu-g++-sysroot
PREFIX=/opt/yupei/graphics/mutter

test "$(uname -m)" = x86_64
test -x "$MESON"
test -x "$NATIVE_WAYLAND/usr/bin/wayland-scanner"
test -d "$SRC/subprojects/gvdb"
test -e "$SYSROOT/usr/lib/aarch64-linux-gnu/libc.so.6"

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
export PATH="$NATIVE_WAYLAND/usr/bin:$PATH"
export PKG_CONFIG_PATH="$NATIVE_WAYLAND/usr/lib/x86_64-linux-gnu/pkgconfig:$NATIVE_WAYLAND/usr/share/pkgconfig"

for package in wayland-server wayland-client wayland-egl wayland-cursor \
               wayland-protocols graphene-gobject-1.0 libdrm gbm libinput \
               libudev gudev-1.0 libsystemd libei-1.0 libdisplay-info \
               libpipewire-0.3 gsettings-desktop-schemas; do
  if ! $PKG_WRAPPER --exists "$package" 2>/dev/null; then
    echo "missing target dependency: $package" >&2
    exit 1
  fi
  path=$($PKG_WRAPPER --path "$package" 2>/dev/null || true)
  case "$path" in
    ""|"$SYSROOT"/*) ;;
    *) echo "host contamination: $package -> $path" >&2; exit 1;;
  esac
done

rm -rf "$BUILD" "$DEST"
"$MESON" setup "$BUILD" "$SRC" --cross-file "$CROSS" \
  --prefix="$PREFIX" --libdir=lib --buildtype=release \
  -Ddocs=false -Dinstalled_tests=false -Dtests=disabled \
  -Dx11=true -Dxwayland=false -Dremote_desktop=false \
  -Dsound_player=false -Dstartup_notification=false -Dprofiler=false
"$MESON" compile -C "$BUILD" -j "$(nproc)"
DESTDIR="$DEST" "$MESON" install -C "$BUILD" --no-rebuild
mkdir -p "$DEST/opt/yupei/graphics/mutter/typelib-cross-disabled"
mv "$DEST"/opt/yupei/graphics/mutter/lib/mutter-16/*.typelib \
   "$DEST/opt/yupei/graphics/mutter/typelib-cross-disabled/"

mkdir -p "$OUT"
tar -C "$DEST" -czf "$OUT/mutter-yupei-debian-arm64.tar.gz" opt
git -C "$SRC" log -1 --format='mutter %H %cI' > "$OUT/mutter-yupei.version"
sha256sum "$OUT/mutter-yupei-debian-arm64.tar.gz" > "$OUT/mutter-yupei-debian-arm64.tar.gz.sha256"
