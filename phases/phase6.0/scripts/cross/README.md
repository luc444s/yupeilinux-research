Cross-build path used for Phase 6.0 AudioReach/FastRPC/pd-mapper:

- `Dockerfile.cross`: native amd64 Debian 13 image with
  `gcc-aarch64-linux-gnu` and native build tools. Build with
  `docker build --platform linux/amd64 -t yupei-phase6-cross -f Dockerfile.cross .`
- `get_sysroot.sh`: run in a Debian 13 amd64 container with arm64 multiarch
  enabled; downloads the Debian 13 arm64 `-dev` dependency closure and extracts
  it into `/work/sysroot` (libc6-dev, glib, expat, dbus, pipewire 1.4.2,
  alsa-lib, yaml, bsd, lzma). This matches the Debian 13 target ABI (glibc
  2.41 / PipeWire 1.4.2) instead of building against newer Arch packages under
  QEMU.
- `cross_build_audio.sh`: run inside `yupei-phase6-cross` with
  `/sysroot` = extracted sysroot and `/work` = phase6.0 archive workspace. It
  clones upstream sources, cross-builds FastRPC, qrtr/pd-mapper, tinyalsa,
  tinycompress, audio-route, AudioReach graphservices/conf/AGM/PAL and the
  PipeWire PAL plugin, applies the same 4-channel PAL map patch as archpad, and
  writes `out-cross/{fastrpc.tar.gz,pd-mapper,audioreach.tar.gz}`.
