# Checkpoint 4.5 — Wi‑Fi, Bluetooth and final Phase 4.0 rootfs

## Accepted hardware result

On the Xiaomi Pad 8 (`yupei_global`, HyperOS OS4.0.2.0, active slot `_b`),
booted only with `fastboot boot` and the unchanged Phase 3 kernel/KMI, the
final rootfs v22 boots to `systemd is-system-running = running` with **0 failed
units** and both WCN7750 radios working.

Rootfs v22 (final; adds GNOME `gsd-rfkill` + `/dev/rfkill` access so Settings shows Bluetooth):

- SHA-256: `d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a`
- Size: `636711832` bytes (see `rootfs-v22.stat`)
- Served during validation as `/tmp/opencode/phase4/http/rootfs.tar.gz`
- KMI untouched: `Module.symvers` SHA-256
  `5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c`

### Wi‑Fi (WCN7750 / WPSS + `qca_cld3_wcn7750`)

- `yupei-firmware.service`, `yupei-vendor-modules.service`,
  `yupei-wifi.service`, `NetworkManager.service` and
  `wpa_supplicant.service` are all `active`.
- `remoteproc2` (`97000000.remoteproc-wpss`) is `running`;
  `icnss2` logs `WLAN FW Initialization done` and `WLAN FW is ready`.
- `/dev/wlan` and `wlan0` appear; `iw dev` shows `wlan0` managed, plus
  `p2p0`/`wifi-aware0`; `nmcli dev wifi rescan` and
  `nmcli dev wifi list` enumerate nearby access points.
- **User confirmed visual Wi‑Fi connection from the GNOME desktop.**
- Evidence: `v15-final.raw`, `v14-final.raw`, `wifi-bt-live.raw`,
  `wifi-qrtr-live.raw`.

### Bluetooth (WCN7750 "Orne" over `/dev/ttyHS0`)

- The five kernel modules in `phases/phase4.0/kernel-bt/` are built from the
  Phase 3 kernel source with Yupei Arch's two Bluetooth patches, then signed
  with the Phase 3 kernel key
  (`sig_key 42:1F:44:1B:54:17:45:59:9B:8D:24:FC:83:39:38:F7:52:6A:27:3B`).
- On a clean boot, `bluetooth-up` now unblocks `bt_power` itself and attaches
  the UART, loads ORNE 1.0 firmware/NVM, and starts `bluetooth.service`
  automatically once `hci0` exists, so GNOME/BlueZ see the adapter instead of
  showing "No Bluetooth Found - plug in a dongle". GNOME Quick Settings can
  still block/unblock it afterwards; rootfs also seeds the systemd-rfkill
  state files to `0`.
- `btmgmt info`: `hci0` present, MAC `A4:C3:BE:1A:05:E5` (from
  `/mnt/vendor/persist/bluetooth/.bt_nv.bin`), `Powered: yes`;
  `bluetoothctl show` shows alias `yupei`; a 5-second scan discovered real
  nearby devices (`TV de Dormitorio`, `Ulanzi light`, `联想thinkplus-TS33-B`,
  etc.).
- Evidence: `v15-final.raw`, `v15-final2.raw`, `bt-uartpm-test.raw`,
  `bt-debug-run2.raw`.

### Desktop / network session

- `yupei-gnome-shell.service` is active; `loginctl` shows an active Wayland
  session for user `yupei` on `seat0`.
- `gnome-keyring` 48.0-1 and `org.freedesktop.secrets` are installed so GNOME
  Shell's NetworkManager secret agent can prompt for Wi‑Fi passwords.
- Evidence: `v15-final.raw`, `v13-final.raw`.

## Root causes fixed in this checkpoint

1. **Firmware mount failure**: `mount-firmware` had its positional arguments
   shifted (`p=$2` etc.), making `yupei-firmware.service` exit 2 and blocking
   both radio units. Fixed to `p=$1; fs=$2; target=$3; opts=$4`; slots fall
   back to `_b` when `slot_suffix` is absent. Partitions (`modem_b`,
   `bluetooth_b`, `persist`) are mounted read-only.
2. **GKI protected symbols**: Phase 3 has `CONFIG_MODULE_SIG_PROTECT=y`.
   Unsigned rebuilt modules failed with `Permission denied` / protected-symbol
   errors. All five Bluetooth modules are signed with
   `out-baseline/certs/signing_key.pem` + `signing_key.x509` using the kernel
   `scripts/sign-file sha1`.
3. **BT power RFKILL binding**: `pinctrl-spmi-gpio`/`pinctrl-spmi-mpp` were
   missing from the filtered vendor loader, so `soc:bt_tuna` stayed deferred
   and never created `bt_power`. Added both (and `rfkill`) before `btpower`;
   `btpower` is loaded before `icnss2`. The two drivers share `GPIO_80`;
   `icnss2` logs a non-fatal pinctrl conflict (`pin GPIO_80 already requested
   by soc:bt_tuna`), while Wi‑Fi and Bluetooth both work. This ordering is a
   deliberate Debian adaptation from Arch's full stock module list.
4. **WPSS remoteproc / QMI**: `smp2p`, `smp2p_sleepstate` and
   `qcom_q6v5_pas` are loaded before `icnss2`. `qrtr-smd` is required for
   QRTR-over-GLINK QMI to WPSS; without it WPSS booted but `icnss2` never
   received `WLAN FW Initialization done`. Added `qrtr-smd` before `icnss2`.
5. **`cfg80211` / `qca_cld3`**: previously `cfg80211` failed because `rfkill`
   was not yet loaded. With `rfkill` in the vendor order, `wifi-up` loads
   `cfg80211` + `qca_cld3_wcn7750`, writes `ON` to `/dev/wlan` and gets
   `wlan0`. Stock firmware symlinks
   `wlan/qca_cld/wcn7750/{wlan_mac.bin -> /mnt/vendor/persist/wlan/wlan_mac.bin,
   WCNSS_qcom_cfg.ini -> /vendor/etc/wifi/wcn7750/...}` are present.
6. **Bluetooth NVM timeout**: the GENI UART runtime-autosuspends after 150 ms.
   During the final NVM TLV segment the controller paused to validate NVM, the
   UART suspended and the response was lost, leaving the controller
   unresponsive. Instrumented `btqca` showed segments 0..39 acknowledged in
   ~1 ms and only segment 40 timing out. Keeping
   `ttyHS0/device/power/control=on` across the whole setup completes the NVM
   (`QCA setup on UART is completed`); the script restores `auto` on detach.
   The script also detects completion by the kernel dmesg line instead of
   piping `btmgmt info` (which could hang in the service), and starts
   `bluetooth.service` once `hci0` exists because Debian's unit is skipped at
   boot by `ConditionPathIsDirectory=/sys/class/bluetooth`.
7. **Passwords from GNOME**: installed `gnome-keyring` (and its Secret Service
   D-Bus activation) in the rootfs; NetworkManager + `wpa_supplicant` and the
   stock Android Wi‑Fi configs are enabled.

8. **GNOME "No Bluetooth Found" (Settings panel) and shell ordering**: GNOME Shell started before `hci0`/`bluetoothd` and initialized `GnomeBluetooth.Client` without an adapter (restarting GNOME also left the old pam_systemd-scoped shell alive). `yupei-gnome-shell.service` now waits in `ExecStartPre` for `/sys/class/bluetooth/hci0` and active `bluetooth.service`, and `ExecStopPost` kills stale `gnome-shell` processes; the udev/libgnome-bluetooth client then resolves `default_adapter=/org/bluez/hci0`.
9. **GNOME Settings Bluetooth panel dependencies**: the Bluetooth panel in `gnome-control-center` requires `org.gnome.SettingsDaemon.Rfkill` (`gsd-rfkill`), not just BlueZ. GNOME Shell starts standalone under `dbus-run-session` instead of `gnome-session`, so `yupei-gnome-shell` now launches `/usr/libexec/gsd-rfkill` inside the session bus before `gnome-shell`; `yupei-devnode` creates `/dev/rfkill` as `root:input 0660` (user `yupei` is in `input`). With this, `BluetoothHasAirplaneMode=true` and the Settings panel shows the adapter. Verified with a Bluetooth Logitech M196 mouse (`event11`, `hidraw4`, `BTN_LEFT`/`BTN_RIGHT` received by the kernel and buttons working in GTK/Wayland apps; GNOME Desktop itself has no right-click menu by design).: Debian's
   `bluetooth.service` is skipped at boot while `/sys/class/bluetooth` is
   missing, and `btpower` registers `bt_power` soft-blocked, so `hci0` did
   not exist and GNOME reported no Bluetooth adapter. `bluetooth-up` now
   unblocks Bluetooth at service start, detects setup completion from the
   kernel log, and starts `bluetooth.service` after `hci0` appears.
10. **Black screen / false ESD on first GNOME unblank**: on the clean v18
   boot the panel ESD error lines (TLMM GPIO 47 and 116, active-high level
   IRQ) were fetched high on the first DSI unblank, so `msm_drm` logged
   `esd irq trigging` and `PANEL_DEAD`, leaving the backlight off while KMS
   stayed active. The hardware was fine (Android displayed normally). A
   oneshot `yupei-display-prime.service` now runs `kmsatomic-archpad 2 2`
   (two-plane atomic modeset, no backlight) before `yupei-gnome-shell.service`;
   its short modeset/off cycle settles the panel, and GNOME's later unblank
   enables the ESD IRQ with the lines low (no `PANEL_DEAD`; user confirmed
   GNOME is visible). This mirrors the Arch boot-splash/presenter early panel
   initialization without using a headless presenter or X11.

## Known limitations / notes

- Bluetooth starts **rfkill soft-blocked** to save battery, as in Yupei Arch;
  enable it from GNOME Quick Settings (or `rfkill unblock bluetooth`). Basic
  BLE/BR‑EDR scan and adapter operation work; `bluetoothd` logs non-fatal
  missing `bnep`/RFCOMM profile warnings from the GKI kernel config.
- The rootfs is still RAM-only (`tmpfs`, downloaded per boot). NetworkManager
  connections/pairings made in a session are not persisted across reboots until
  the persistent-rootfs/dual-boot phase; Android Wi‑Fi credentials are not
  automatically imported.
- Arch helper scripts (`bluetooth-up`, `wifi-up`, `mount-firmware`) remain
  derived from `/tmp/opencode/archpad` without an explicit upstream LICENSE;
  provenance/provenance-review note in `ARCH_REFERENCE.md` still applies.
