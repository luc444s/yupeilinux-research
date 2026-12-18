# Yupei Arch reference policy

Phase 4 uses `/tmp/opencode/archpad` (commit
`623f98275210b5e65109da1f2cb65686551eaf56`) as its canonical hardware and
graphics reference.

Directly retained concepts:

- stock `modules.load` ordering for vendor modules;
- `render` group, mode `0660` and `uaccess` for KGSL and DMA heaps;
- Zink over Turnip through `GALLIUM_DRIVER=zink` and
  `MESA_LOADER_DRIVER_OVERRIDE=zink`;
- SDE virtual/writeback connector suppression;
- `yupei-touchd` behavior and systemd restart policy;
- Mesa Adreno 825 support and Mutter split-scanout/8-bpc/backlight patches.

Debian/Fase 3 adaptations must be minimal and recorded. The current necessary
adaptation is `yupei-devnode`: Arch relies on devtmpfs, while the preserved
Phase 3 kernel has `CONFIG_DEVTMPFS=n`. It creates only allowlisted desktop
nodes from sysfs/uevent major/minor data, retaining the Arch permission model.

The Arch helper sources currently have no explicit repository LICENSE. Their
provenance must remain documented and redistribution must wait for a license
review or an independent reimplementation.
