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

Additional minimal Debian adaptations added in checkpoint 4.5 (connectivity):

- **Firmware mounts**: `yupei-firmware.service` mounts active-slot `modem`,
  `bluetooth` and `persist` read-only before udev/vendor modules; slot falls
  back to `_b` because Phase 3 bootconfig exposes no `slot_suffix`.
- **Kernel-signed BT modules**: Arch rebuilds `hci_uart`/`btqca` inside its
  kernel; the preserved Phase 3 kernel enables GKI module-signature
  protection, so the same two Arch Bluetooth patches are built as modules and
  signed with the Phase 3 signing key (KMI/Module.symvers unchanged).
- **Vendor module subset order**: `pinctrl-spmi-gpio`, `pinctrl-spmi-mpp`,
  `smp2p`, `smp2p_sleepstate`, `rfkill`, `qcom_q6v5_pas`, `qrtr-smd`,
  `btpower` and `icnss2` are loaded explicitly before the display/touch/GPU
  set. `btpower` is ordered before `icnss2` to satisfy the shared `GPIO_80`
  pinctrl; Arch's full stock list avoids the filtered-loader omissions.
- **WCN7750 UART PM**: `bluetooth-up` keeps `ttyHS0`'s parent device at
  `power/control=on` during firmware/NVM download (restoring `auto` when
  detached); otherwise GENI runtime autosuspend drops the final NVM response.
  It starts `bluetooth.service` after `hci0` appears because Debian's unit is
  skipped at boot by `ConditionPathIsDirectory=/sys/class/bluetooth`.
- **Network desktop integration**: Debian rootfs installs NetworkManager,
  wpa_supplicant, BlueZ 5.82, bluez-tools, `iw`, `rfkill`,
  `gnome-bluetooth-sendto` and `gnome-keyring` (Secret Service for GNOME's
  Wi‑Fi password prompt); stock Android `/vendor/etc/wifi` configs are copied
  read-only into the rootfs.
- **Panel priming before GNOME**: Arch initializes the dual-DSI panel early
  with `yupei-bootlog`/`kmsatomic`; on Debian the clean GNOME unblank could
  trip a false panel ESD IRQ (`PANEL_DEAD`). `yupei-display-prime.service`
  runs the existing `kmsatomic-archpad 2 2` two-plane modeset (without
  backlight) before `yupei-gnome-shell.service`, settling the panel before
  GNOME enables the ESD IRQ. No headless presenter, X11 or Xwayland is used.
- **Boot-time Bluetooth adapter**: Arch starts BlueZ early and its GNOME
  session/UI sees the adapter; Debian's `bluetooth.service` has
  `ConditionPathIsDirectory=/sys/class/bluetooth` and is skipped before the
  UART attach. `bluetooth-up` therefore unblocks `bt_power` at start and starts
  `bluetooth.service` once `hci0` exists (the service still detaches when the
  user blocks Bluetooth again).
- **GNOME wait/cleanup**: `yupei-gnome-shell.service` waits for `hci0` and
  active BlueZ before launching the shell (otherwise libgnome-bluetooth caches
  no default adapter) and kills leftover user-scope `gnome-shell` processes on
  stop/restart.
