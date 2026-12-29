# Yupei pogo governor (Rust, phase 8.6)

## What it does

`yupei-pogo-governor` is a small Rust std-only service that watches
`/sys/class/drm/card0-DSI-1/dpms` (the same Off/On state produced by lid close
and by the power-key screen blank/unblank paths).

Since phase 9.3 it also enforces the GNOME Settings battery charge limiter:
when UPower's `charging-threshold-status` is enabled it stops charging at the
configured threshold (default/udev `CHARGE_LIMIT="79,80"`, capped at 80 %) via
the MCA `charge_enable` vote (`yupei-limiter buck 0/1`). It holds at the cap:
stop at 80 %, resume only if capacity drifts down to 79 % (1 % hold band). `--prepare-upower` creates the fake UPower
threshold files and SW_LID mirror symlinks used by the `upower.service` bridge.
See `../../phase9.3/README.md` for the UPower/udev/polkit integration and live
validation evidence.

- Panel `Off` (after a 1.5 s grace period): cuts the pogo 3.3 V `vdd` rail
  (`pmxr2230_l22`, consumer `5-004c-vdd`) through the small kernel helper
  `/dev/yupei_pogo_pm`.
- Panel `On`: restores `pmxr2230_l22` before the panel unblanks (via
  `/usr/local/bin/yupei-pogo-governor --prepare-on`, called from
  `/usr/lib/yupei/screen-power` for both the lid and power-key paths).
- `/usr/lib/yupei/screen-power` is otherwise unchanged; the original is backed
  up on the tablet as `/root/screen-power.orig-pogo`.

The 1.8 V `dvdd` core rail (`pmxr2230_l23`) is intentionally left enabled.
Cutting both rails was tested and works once, but repeated full power cycles
force the vendor driver to reload firmware and its DRM/I2C resume path races
with that reload, causing kernel crashes/reboots after several cycles. Keeping
`l23` preserves the MCU RAM firmware, so no firmware reload/reset is needed and
the pogo 3.3 V rail is still switched off while the screen is off.

The helper module `yupei_pogo_pm.ko` uses only the exported regulator API
(`regulator_get`, `regulator_enable`, `regulator_force_disable`) and normalizes
the shared `use_count`/consumer count for the force-disable/restore cycle. The
vendor driver stays bound (unbind/rebind and rmmod are unsafe due to vendor
leaks: GPIO 682, IRQ, duplicate WakeUp input, and a crash when unloading
`xiaomi_keyboard_driver`).

## Files

- `src/main.rs`, `Cargo.toml` — Rust governor + battery charge limiter
  (no external crates; std only).
- `kernel-helper/yupei_pogo_pm.c`, `kernel-helper/Makefile` — regulator helper.
- `yupei-pogo-pm-load` — loads helper and creates `/dev/yupei_pogo_pm`.
- `yupei-pogo-governor.service` — systemd unit (enabled).
- `../fixes/screen-power` — pre-wake hook for `panel_power on`.

Installed paths on the tablet:

- `/usr/local/bin/yupei-pogo-governor`
- `/usr/local/sbin/yupei-pogo-pm-load`
- `/opt/yupei/mods/vendor_dlkm/yupei_pogo_pm.ko`
- `/etc/systemd/system/yupei-pogo-governor.service`
- `/usr/lib/yupei/screen-power`

## Build

Rust:

```sh
cd phases/phase8.6/pogo-governor
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
  cargo build --release --target aarch64-unknown-linux-gnu
```

Kernel helper (using the existing kernel build tree):

```sh
source /tmp/opencode/kbuild/env.sh
make -C /tmp/opencode/kbuild/src O=/tmp/opencode/kbuild/out-baseline \
  M=$PWD/kernel-helper ARCH=arm64 LLVM=1 modules
```

## Validation

- `../evidence/pogo-governor-soak-l22-30cycles.txt`: 30/30 off/on cycles
  completed, each Off state `l22=disabled,l23=enabled`, each On state
  `l22=enabled,l23=enabled`, service stayed active, final `_version176x`:
  `Connected=[1] Power=[1] POGOPIN=[OK] versionKeyboard=[119] ...`, failures 0.
- `../evidence/pogo-governor-prewake-5cycle.txt` and earlier logs record the
  full dual-rail experiments and the cutoff decision; those are not claimed
  stable.
