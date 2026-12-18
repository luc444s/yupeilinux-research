# Checkpoint 4.2 — Debian hardware bootstrap

## First cold boot

Booted only with `fastboot boot` using the unchanged Phase 3 kernel/image.
The stock module chains reached working probe state:

- `msm_drm` initialized the dual-DSI panel and `/sys` DRM devices;
- `msm_kgsl` initialized KGSL, Gen8 GMU and its IOMMU contexts;
- `nt36532_touch` and `xiaomi_touch` probed;
- USB NCM recovery remained reachable at `172.16.42.1:23`.

The checkpoint was initially **not accepted**. Evidence in `device-check.raw`
showed:

1. D-Bus could not open `/dev/null`, which was a nonstandard regular file;
2. the Debian-only sysfs devnode helper had a shell declaration bug;
3. separate display and touch loaders raced while recursively loading shared
   dependencies.

## Live correction and design change

`device-livefix.raw` proves the corrected helper creates character-special core
nodes, DRM/KGSL/touch/input nodes with the Yupei Arch group model, and restores
active D-Bus and `yupei-touchd`. Hardware nodes stay `0660`; only standard
`null`, `zero`, `full`, `random`, and `urandom` are `0666`.

The permanent design now follows Yupei Arch's single ordered vendor-module
load rather than concurrent per-subsystem services.

## Second cold boot

`cold2-device.raw` shows `systemctl is-system-running=running`, zero failed
units, active D-Bus, serial stock module loading, active `yupei-touchd`, and
correct character nodes for DRM, KGSL and the physical touch devices. KGSL
bound the Gen8 GMU and all three user/LPAC/secure IOMMU contexts.

One dynamic-event defect remained: the uinput `yupei-thp-touch` appeared as
`/sys/class/input/event4` after the boot scan, but udev passed
`DEVNAME=/dev/input/event4`; the helper expected the sysfs spelling
`input/event4`. `cold2-touch-node.raw` records the missing node and
`cold2-eventfix.raw` proves that stripping the `/dev/` prefix makes the actual
udev change event create it as `root:input 0660`. Rootfs v4 contains this fix;
a final cold boot is required before accepting the checkpoint.

## Third cold boot — accepted

`cold3-device.raw` is the acceptance evidence for rootfs v4
(`c01041050da8348d4f8d5ac6c15f21cc4c0db4575b52d1488e482976267c5960`):

- Linux 6.6.118 Phase 3 kernel and systemd PID 1;
- `systemctl is-system-running` reports `running`, with zero failed units;
- D-Bus, devnode bootstrap, ordered vendor-module loader and touch daemon are
  active without any live repair;
- DRM card/render, KGSL, Xiaomi touch, uinput and all event nodes are character
  devices with the expected `video`, `render` or `input` group and mode `0660`;
- `/dev/input/event4` exists automatically and identifies as
  `yupei-thp-touch`;
- `msm_drm`, `msm_kgsl`, Gen8 GMU/IOMMU, NT36532 firmware and touch frame mmap
  all initialize successfully;
- recovery has exactly one TCP listener, `172.16.42.1:23` on USB NCM.

udev still logs `Failed to apply ACL: Operation not supported` because this
kernel/filesystem combination cannot store its seat ACL. This is non-fatal and
does not broaden access: the sysfs fallback applies the Yupei Arch group model
and mode `0660` directly.

**Checkpoint 4.2 status: PASS.**
