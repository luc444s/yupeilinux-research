# Mutter build for Debian 13 ARM64

Yupei Arch uses Mutter 51.0 with three display patches. Debian 13's GNOME stack
is older (Wayland 1.23 vs 1.26, libinput 1.28 vs 1.31, gsettings-desktop-schemas
48), so the Debian-compatible source is Mutter 48.4
(`d7dc2308e095f4267c7e5994b4d66b5f991b7afc`). The graphics behavior from Yupei
Arch is preserved:

- `0001-native-split-primary-plane-for-dual-mixer-panels.patch` applies
  unchanged: on `msm_drm` panels wider than 2560 px, scanout is split between
  the primary plane and a second overlay plane. Hardware KMS confirmed planes
  1600x2136+0+0 and 1600x2136+1600+0 at 3200x2136@120.
- `0002-native-use-8bpc-scanout-on-msm-drm-mutter48.patch` adapts the 8-bpc
  patch to Mutter 48's explicit `MetaEgl`/`EGLDisplay` GBM chooser call while
  keeping the `default_formats + 4` slice and `MUTTER_DISABLE_10BPC` override.
- `0003-backlight-sysfs-perceptual-curve-for-raw-backlights.patch` targets a
  backlight sysfs backend that does not exist in Mutter 48; it is retained as
  an upstream reference and documented as a divergence rather than silently
  reintroduced with invented architecture.
- `0004-fix-xwayland-guard.patch` fixes the Mutter 48 build when X11 client
  support is on but XWayland is disabled; GNOME Shell 48 needs the X11 client
  ABI symbols even in a Wayland-only session. X11/Xwayland is not started.
- `gvdb` is pinned to Yupei Arch's `b54bc5da25127ef416858a3ad92e57159ff565b3`.

The build uses `-Ddocs=false -Dinstalled_tests=false -Dtests=disabled
-Dxwayland=false -Dremote_desktop=false -Dsound_player=false
-Dstartup_notification=false -Dprofiler=false` and release optimization.

## Runtime integration

GNOME Shell 48.7 from Debian uses the system Cogl/Clutter/Mtk shared libraries
and typelibs. Our patched `libmutter-16.so` (which contains all display
patches) is loaded via `LD_LIBRARY_PATH=/opt/yupei/graphics/mutter/lib:...`.
The cross-built Cogl/Clutter/Meta typelibs from `g-ir-scanner` are moved to
`/opt/yupei/graphics/mutter/typelib-cross-disabled`: loading them together
with GNOME Shell 48.7 triggered a GJS `CoglColor` boxed-type assertion. The
build script performs that move in the installed artifact and the session
script points `GI_TYPELIB_PATH` at Debian's `/usr/lib/aarch64-linux-gnu/mutter-16`
and `/usr/lib/aarch64-linux-gnu/girepository-1.0`.
