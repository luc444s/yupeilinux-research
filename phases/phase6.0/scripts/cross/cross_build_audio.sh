#!/bin/bash
set -euo pipefail
SYSROOT=${SYSROOT:-/sysroot}
WORK=${WORK:-/work}
OUT=${OUT:-$WORK/out-cross}
B=${B:-/tmp/phase6-build}
D=$B/audioreach-dest
export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/aarch64-linux-gnu/pkgconfig:$SYSROOT/usr/share/pkgconfig:$SYSROOT/usr/lib/pkgconfig"
export PKG_CONFIG_PATH=""
export CC=aarch64-linux-gnu-gcc
export CXX=aarch64-linux-gnu-g++
export AR=aarch64-linux-gnu-ar
export RANLIB=aarch64-linux-gnu-ranlib
export STRIP=aarch64-linux-gnu-strip
export CFLAGS="--sysroot=$SYSROOT -O2"
export CXXFLAGS="--sysroot=$SYSROOT -O2"
export CPPFLAGS="--sysroot=$SYSROOT"
export LDFLAGS="--sysroot=$SYSROOT"
export HOST=aarch64-linux-gnu
export BUILD=x86_64-linux-gnu
JOBS=${JOBS:-4}
if [ "${CLEAN:-0}" = 1 ]; then rm -rf "$B" "$D"; fi
rm -rf "$OUT"
mkdir -p "$B" "$OUT" "$D"

get() { # get <dir> <url> [branch]
    [ -d "$B/$1" ] || git clone -q --depth 1 ${3:+-b "$3"} "$2" "$B/$1"
}
fix_la() { # rewrite /usr/lib in installed libtool archives to the sysroot path (idempotent)
    find "$D/usr" "$SYSROOT/usr" -name '*.la' -type f 2>/dev/null | while IFS= read -r f; do
        python3 - "$f" "$SYSROOT" <<'PYFIX'
import sys, re
f, sr = sys.argv[1], sys.argv[2]
try:
    txt = open(f).read()
except OSError:
    sys.exit(0)
out = []
pat = re.compile(r'(?<!' + re.escape(sr) + r')/usr/lib')
for line in txt.splitlines(True):
    if line.startswith('dependency_libs='):
        line = line.replace(sr + sr, sr)
        line = pat.sub(sr + '/usr/lib', line)
        while sr + sr in line:
            line = line.replace(sr + sr, sr)
    out.append(line)
open(f, 'w').write(''.join(out))
PYFIX
    done
}
merge_stage() { # copy installed files into sysroot so subsequent builds find them
    if [ -d "$D/usr" ]; then mkdir -p "$SYSROOT/usr"; cp -a "$D/usr/." "$SYSROOT/usr/"; fi
    if [ -d "$D/etc" ]; then mkdir -p "$SYSROOT/etc"; cp -a "$D/etc/." "$SYSROOT/etc/"; fi
    fix_la
    return 0
}

echo "=== clone sources"
get fastrpc        https://github.com/quic/fastrpc
get tinyalsa       https://github.com/tinyalsa/tinyalsa
get tinycompress   https://github.com/alsa-project/tinycompress
get audio-utils    https://github.com/AudioReach/audioreach-audio-utils main
get graphservices  https://github.com/AudioReach/audioreach-graphservices
get kernel         https://github.com/AudioReach/audioreach-kernel
get graphmgr       https://github.com/AudioReach/audioreach-graphmgr
get pal            https://github.com/AudioReach/audioreach-pal
get conf           https://github.com/AudioReach/audioreach-conf
get pipewire-plugin https://github.com/AudioReach/audioreach-pipewire-plugin
get qrtr           https://github.com/linux-msm/qrtr
get pd-mapper      https://github.com/linux-msm/pd-mapper

echo "=== fastrpc"
cd "$B/fastrpc"
[ -x configure ] || autoreconf -fi >/dev/null 2>&1
./configure -q --host="$HOST" --build="$BUILD" --prefix=/usr/local --sysconfdir=/etc
make -s -j"$JOBS"
make -s DESTDIR="$B/fastrpc-dest" install
rm -rf "$B/fastrpc-dest/usr/lib/systemd" "$B/fastrpc-dest/usr/lib/udev" \
       "$B/fastrpc-dest/lib/systemd" "$B/fastrpc-dest/lib/udev" "$B/fastrpc-dest/usr/lib/sysusers.d"
if [ -d "$B/fastrpc-dest/usr/local/lib" ]; then
    mkdir -p "$SYSROOT/usr/local/lib"
    cp -a "$B/fastrpc-dest/usr/local/lib/." "$SYSROOT/usr/local/lib/"
fi

echo "=== qrtr + pd-mapper"
cat > "$B/meson-cross.ini" <<'EOM'
[binaries]
c = 'aarch64-linux-gnu-gcc'
cpp = 'aarch64-linux-gnu-g++'
ar = 'aarch64-linux-gnu-ar'
strip = 'aarch64-linux-gnu-strip'
pkgconfig = 'pkg-config'
[properties]
sys_root = '/sysroot'
[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOM
meson setup "$B/qrtr/build" "$B/qrtr" --cross-file "$B/meson-cross.ini" -Dprefix=/usr -Dlibdir=lib -Ddefault_library=static >/dev/null
ninja -C "$B/qrtr/build" >/dev/null
DESTDIR="$B/qrtr-dest" ninja -C "$B/qrtr/build" install >/dev/null
cd "$B/pd-mapper"
sed -i 's|^\tfw_sysfs_path\[n - 1\] = .\\0.;|\tfw_sysfs_path[n] = 0;\n\tif (fw_sysfs_path[n - 1] == 0x0a)\n\t\tfw_sysfs_path[n - 1] = 0;|' pd-mapper.c
grep -q 'fw_sysfs_path\[n\] = 0' pd-mapper.c
aarch64-linux-gnu-gcc --sysroot="$SYSROOT" -O2 -Wall -I"$B/qrtr-dest/usr/include" -o "$OUT/pd-mapper" *.c "$B/qrtr-dest/usr/lib/libqrtr.a" -llzma

echo "=== tinyalsa"
cat > "$B/cmake-cross.cmake" <<'EOM'
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER aarch64-linux-gnu-gcc)
set(CMAKE_CXX_COMPILER aarch64-linux-gnu-g++)
set(CMAKE_SYSROOT /sysroot)
set(CMAKE_FIND_ROOT_PATH /sysroot)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
EOM
cmake -S "$B/tinyalsa" -B "$B/tinyalsa/cbuild" -DCMAKE_TOOLCHAIN_FILE="$B/cmake-cross.cmake" \
    -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DBUILD_SHARED_LIBS=ON -DTINYALSA_USES_PLUGINS=ON -DTINYALSA_BUILD_UTILS=ON >/dev/null
cmake --build "$B/tinyalsa/cbuild" -j"$JOBS" >/dev/null
DESTDIR="$D" cmake --install "$B/tinyalsa/cbuild" >/dev/null
merge_stage

autobuild() { # autobuild <dir> [configure args...]
    local d=$1; shift
    echo "=== $d"
    cd "$B/$d"
    [ -x configure ] || autoreconf -fi >/dev/null 2>&1
    ./configure -q --host="$HOST" --build="$BUILD" --prefix=/usr --sysconfdir=/etc "$@"
    make -s -j"$JOBS"
    make -s DESTDIR="$D" install >/dev/null
    merge_stage
}
autobuild tinycompress
autobuild audio-utils/audio-route
CPPFLAGS="--sysroot=$SYSROOT -I$B/kernel/include/uapi" \
    autobuild graphservices --with-syslog --with-glib --without-cutils \
    --without-ats_transport_tcp_ip --without-ats_data_logging --with-audio_dma_support --with-qcom
autobuild conf --with-qcom
autobuild graphmgr --with-glib --with-syslog --with-no-ipc
autobuild pal --with-glib --with-syslog
grep -q "yupei: 4ch playback map" "$B/pipewire-plugin/src/pw-pal-plugin.c" || perl -0pi -e '
    s{(        udata->stream_attributes->out_media_config.ch_info.ch_map\[1\] = PAL_CHMAP_CHANNEL_FR;\n)}
     {$1        if (udata->info.channels >= 4) { /* yupei: 4ch playback map */
            udata->stream_attributes->out_media_config.ch_info.ch_map[2] = PAL_CHMAP_CHANNEL_LB;
            udata->stream_attributes->out_media_config.ch_info.ch_map[3] = PAL_CHMAP_CHANNEL_RB;
        }
} or die "pw-pal-plugin: playback ch_map not found\n";
' "$B/pipewire-plugin/src/pw-pal-plugin.c"
# Upstream plugin Makefile links -lpal while newer PAL installs SONAME
# libaudioreach-pal.so; provide the compatibility symlink for the link step.
ln -sfn libaudioreach-pal.so "$SYSROOT/usr/lib/libpal.so"
# Debian 13 ships PipeWire 1.4.2, which predates
# struct spa_audio_info_mp3.channel_mode (added later). Our profile does not
# use the MP3 compress-offload sink; drop that field initialization so the
# plugin builds against the target PipeWire headers.
python3 - "$B/pipewire-plugin/src/pw-pal-plugin.c" <<'PYPATCH'
import sys
p=sys.argv[1]
s=open(p).read()
old="""        codec_info.info.mp3.channel_mode =
            udata->codec_channels == 1 ?
            SPA_AUDIO_MP3_CHANNEL_MODE_MONO :
            SPA_AUDIO_MP3_CHANNEL_MODE_STEREO;
"""
new="""        /* yupei/Debian 13 PipeWire 1.4.2: mp3.channel_mode did not exist yet;
         * the MP3 compress-offload sink is disabled in 50-yupei-pal.conf. */
"""
if old in s:
    s=s.replace(old,new)
if "info.mp3.channel_mode" in s:
    sys.exit("pw-pal-plugin: unexpected mp3.channel_mode use remains")
open(p,"w").write(s)
PYPATCH
autobuild pipewire-plugin
rm -f "$D/usr/share/pipewire/pipewire.conf.d/pw-pal-plugin.conf"

echo "=== pack"
tar -C "$B/fastrpc-dest" -czf "$OUT/fastrpc.tar.gz" .
tar -C "$D" -czf "$OUT/audioreach.tar.gz" --exclude=./usr/include --exclude='*.la' --exclude='*.a' .
ls -lh "$OUT"
file "$OUT/pd-mapper" "$B/fastrpc-dest/usr/local/sbin/adsprpcd" 2>&1 || true
(
    echo "archpad 623f98275210b5e65109da1f2cb65686551eaf56 copied scripts unmodified"
    for d in fastrpc tinyalsa tinycompress audio-utils graphservices kernel graphmgr pal conf pipewire-plugin qrtr pd-mapper; do
        [ -d "$B/$d/.git" ] || continue
        echo "$d $(git -C "$B/$d" rev-parse HEAD) $(git -C "$B/$d" log -1 --format=%cI)"
    done
) > "$OUT/BUILD_COMMITS.txt"
